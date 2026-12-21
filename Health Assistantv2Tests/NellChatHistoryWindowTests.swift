import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

#if DEBUG
/// Uses the production wire encoder, response parser, lifecycle and ledger
/// arithmetic. No Keychain, shared defaults, live HTTP or persistent stores.
@MainActor
final class SyntheticChatSession {
    let controller = PersistenceController(inMemory: true)
    var context: ModelContext { controller.container.mainContext }
    var grant: NellAIConsent?
    var ledger = NellAIUsageLedger()
    var requests: [NellChatRequest] = []
    var replies: [ChatReply] = []
    var duringExchange: (@MainActor () throws -> Void)?
    let coordinator = NellAIRequestCoordinator()

    init(provider: NellAIProvider = .openAI, groups: Set<NellAIContextGroup> = []) {
        grant = NellAIConsent(provider: provider, revision: UUID(), savedContext: !groups.isEmpty,
                              version: 2, paidGeminiProject: provider == .gemini, contextGroups: groups)
    }

    func makeEngine() -> ChatEngine {
        let service = NellChatService(active: { self.grant }, budget: { 500 }, usage: { self.ledger },
                                      send: { try await self.send($0) })
        let engine = ChatEngine(modelContext: context, service: service)
        engine.updateNetwork(true)
        return engine
    }

    func run(_ engine: ChatEngine, _ text: String = "Request") async throws {
        let task = try #require(engine.send(text))
        await task.value
    }

    private func send(_ chat: NellChatRequest) async throws -> ChatReply {
        let provider = chat.grant.provider
        let model = provider.coachModel
        let estimate = try NellAIRequestLifecycle.estimate(body: chat.body, provider: provider,
                                                          model: model, maxTokens: NellChatRequest.maxTokens)
        var request = URLRequest(url: provider.endpoint)
        request.httpBody = chat.body
        return try await NellAIRequestLifecycle.perform(
            request: request, provider: provider, model: model, operation: .coach, estimate: estimate,
            validate: {
                try Task.checkCancellation()
                guard self.grant == chat.grant, !self.coordinator.isBackgrounded else {
                    throw AIClientError.connectionChanged
                }
            },
            reserve: {
                try self.ledger.reserve(provider: provider, model: model, operation: .coach,
                                        estimatedMicroUSD: estimate, budgetCents: 500)
            },
            settle: { self.ledger.settle($0, tokens: $1) },
            exchange: { request in
                try await self.coordinator.exchange(request) { @MainActor _ in
                    self.requests.append(chat)
                    try self.duringExchange?()
                    let reply = self.replies.isEmpty
                        ? ChatReply(text: "Done", toolCalls: []) : self.replies.removeFirst()
                    return try self.response(reply, provider: provider)
                }
            })
    }

    private func response(_ reply: ChatReply, provider: NellAIProvider) throws -> NellAIHTTPResult {
        let root: [String: Any]
        if provider == .anthropic {
            var blocks: [[String: Any]] = []
            if !reply.text.isEmpty { blocks.append(["type": "text", "text": reply.text]) }
            for call in reply.toolCalls {
                blocks.append(["type": "tool_use", "id": call.id, "name": call.name,
                               "input": try NellAIWire.object(call.inputJSON)])
            }
            root = ["stop_reason": reply.toolCalls.isEmpty ? "end_turn" : "tool_use", "content": blocks,
                    "usage": ["input_tokens": 10, "output_tokens": 5]]
        } else {
            var message: [String: Any] = ["content": reply.text]
            if let metadata = reply.providerMetadataJSON {
                message["extra_content"] = try NellAIWire.object(metadata)
            }
            message["tool_calls"] = try reply.toolCalls.map { call -> [String: Any] in
                var block: [String: Any] = ["id": call.id, "type": "function",
                    "function": ["name": call.name, "arguments": call.inputJSON]]
                if let metadata = call.providerMetadataJSON {
                    block["extra_content"] = try NellAIWire.object(metadata)
                }
                return block
            }
            let reason = reply.toolCalls.isEmpty ? "stop" : "tool_calls"
            let choice: [String: Any] = ["finish_reason": reason, "message": message]
            root = ["choices": [choice], "usage": ["prompt_tokens": 10, "completion_tokens": 5]]
        }
        return NellAIHTTPResult(status: 200, body: try JSONSerialization.data(withJSONObject: root))
    }

    func lastBodyContains(_ marker: String) -> Bool {
        guard let data = requests.last?.body else { return false }
        return String(decoding: data, as: UTF8.self).contains(marker)
    }
}

@MainActor
struct NellChatHistoryWindowTests {
    private func tool(_ id: String) -> ChatToolCall {
        ChatToolCall(id: id, name: "get_recent_summaries", inputJSON: "{}")
    }

    /// Check actual provider message shapes without emitting request data on failure.
    private func pairedBatches(_ request: NellChatRequest) throws -> [[String]] {
        guard let root = try JSONSerialization.jsonObject(with: request.body) as? [String: Any],
              let messages = root["messages"] as? [[String: Any]] else { throw AIClientError.invalidRequest }
        var batches: [[String]] = []
        var pending: [String] = []
        for message in messages {
            if request.grant.provider == .anthropic {
                guard let blocks = message["content"] as? [[String: Any]] else { throw AIClientError.invalidRequest }
                let results = blocks.compactMap { $0["tool_use_id"] as? String }
                guard results == pending else { throw AIClientError.incompleteReply }
                pending = blocks.compactMap { $0["id"] as? String }
            } else if let result = message["tool_call_id"] as? String {
                guard pending.first == result else { throw AIClientError.incompleteReply }
                pending.removeFirst()
                continue
            } else {
                guard pending.isEmpty else { throw AIClientError.incompleteReply }
                let calls = message["tool_calls"] as? [[String: Any]] ?? []
                pending = calls.compactMap { $0["id"] as? String }
            }
            if !pending.isEmpty { batches.append(pending) }
        }
        guard pending.isEmpty else { throw AIClientError.incompleteReply }
        return batches
    }

    @Test func exactWireBoundaryCountsSystemAndToolsForEveryProvider() throws {
        for provider in NellAIProvider.allCases {
            let grant = NellAIConsent(provider: provider, revision: UUID(), savedContext: true,
                                      version: 1, paidGeminiProject: provider == .gemini)
            let current = ChatExchange(userText: "é")
            let prior = try ChatExchange.Completed(ChatExchange(userText: "Previous"),
                                                    final: ChatReply(text: "Done", toolCalls: []))
            let base = try NellAIWire.body(provider: provider, model: provider.coachModel,
                                           maxTokens: NellChatRequest.maxTokens, turns: prior.turns + current.turns,
                                           tools: ChatEngine.tools, system: "")
            try #require(base.count < 65_536)
            let padding = String(repeating: "A", count: 65_536 - base.count)
            var window = NellChatWindow()
            window.commit(prior)
            let exact = try window.prepare(current, grant: grant, tools: ChatEngine.tools, system: padding)
            let exactSize = exact.body.count
            let exactTurns = exact.turns.count
            #expect(exactSize == 65_536 && exactTurns == 3)
            let reduced = try window.prepare(current, grant: grant, tools: ChatEngine.tools, system: padding + "A")
            let currentOnly = reduced.turns == current.turns && reduced.body.count <= 65_536
            #expect(currentOnly)
        }
    }

    @Test func multipleCallsAndConsecutiveRoundsEvictAsOneExchange() async throws {
        for provider in NellAIProvider.allCases {
            let session = SyntheticChatSession(provider: provider, groups: [.summaries])
            let engine = session.makeEngine()
            session.replies = [.init(text: "First", toolCalls: [tool("a"), tool("b")]),
                               .init(text: "", toolCalls: [tool("c")])]
            try await session.run(engine, "Original")
            for index in 1...5 { try await session.run(engine, "Next-\(index)") }
            try #require(session.requests.count == 8)
            let batches = try session.requests.map { try pairedBatches($0) }
            #expect(batches[1] == [["a", "b"]])
            #expect(batches[2...6].allSatisfy { $0 == [["a", "b"], ["c"]] })
            #expect(batches[7].isEmpty)
            let counts = session.requests.map { $0.turns.count }
            #expect(counts == [1, 3, 5, 7, 9, 11, 13, 9])
            let retained = session.lastBodyContains("Next-1") && !session.lastBodyContains("Original")
            #expect(retained)
            #expect(engine.items.count == 13)
            #expect(session.ledger.entries.count == 8)
            #expect(session.ledger.entries.allSatisfy { $0.status == .reported })
        }
    }

    @Test func byteEvictionIncludesUTF8AndGeminiMetadataAndDoesNotReappear() async throws {
        let session = SyntheticChatSession(provider: .gemini, groups: [.summaries])
        let engine = session.makeEngine()
        try await session.run(engine, "Oldest" + String(repeating: "🏃", count: 2_900))
        try await session.run(engine, "Keep")
        var call = tool("signature")
        let padding = String(repeating: "A", count: 26_000)
        call.providerMetadataJSON = #"{"google":{"thought_signature":"call\#(padding)"}}"#
        let metadata = #"{"google":{"thought_signature":"turn\#(padding)"}}"#
        session.replies = [.init(text: "", toolCalls: [call], providerMetadataJSON: metadata)]
        try await session.run(engine, "Current")
        try #require(session.requests.count == 4)
        let retained = session.lastBodyContains("Keep") && session.lastBodyContains("Current")
            && session.lastBodyContains("callAAAA") && session.lastBodyContains("turnAAAA")
            && !session.lastBodyContains("Oldest")
        #expect(retained)
        try await session.run(engine, "Next")
        let replayed = session.lastBodyContains("callAAAA") && !session.lastBodyContains("Oldest")
        #expect(replayed)
        let counts = session.requests.map { $0.body.count }
        #expect(counts.allSatisfy { $0 <= 65_536 })
        #expect(engine.items.count == 8)
    }

    @Test func oversizedInitialWireBodyKeepsDraftAndNeverReserves() async throws {
        let session = SyntheticChatSession()
        let engine = session.makeEngine()
        let grant = try #require(session.grant)
        // Each interior control byte needs a six-byte JSON escape.
        engine.draft = "A" + String(repeating: "\u{1}", count: 11_900) + "B"
        let rejected = engine.sendDraft(to: grant) == nil
        #expect(rejected)
        #expect(engine.draft.utf8.count == 11_902)
        #expect(engine.items.isEmpty && !engine.isThinking)
        #expect(engine.errorMessage != nil)
        #expect(session.requests.count == 0 && session.ledger.entries.isEmpty)
        try await session.run(engine)
        let count = session.requests.last?.turns.count
        #expect(count == 1)
    }

    @Test func oversizedActiveRoundDoesNotDispatchOrCommitPartialHistory() async throws {
        let session = SyntheticChatSession(groups: [.profile])
        let engine = session.makeEngine()
        let profile = HealthProfile()
        profile.goalDetail = String(repeating: "é", count: 10_900)
        session.context.insert(profile)
        try session.context.save()
        try await session.run(engine, "Checkpoint")
        let calls = (1...3).map { ChatToolCall(id: "p\($0)", name: "get_health_profile", inputJSON: "{}") }
        session.replies = [.init(text: "", toolCalls: calls)]
        try await session.run(engine, "TooMuch")
        #expect(engine.errorMessage != nil)
        #expect(session.requests.count == 2 && session.ledger.entries.count == 2)
        try await session.run(engine)
        let restored = session.lastBodyContains("Checkpoint") && !session.lastBodyContains("TooMuch")
        #expect(restored)
        let count = session.requests.last?.turns.count
        #expect(count == 3)
    }

    @Test func individualOversizedResultIsReplacedWithBoundedMatchingResult() async throws {
        let session = SyntheticChatSession(groups: [.profile])
        let engine = session.makeEngine()
        let profile = HealthProfile()
        profile.generalPreferences = "LongMarker" + String(repeating: "é", count: 13_000)
        session.context.insert(profile)
        try session.context.save()
        session.replies = [.init(text: "", toolCalls: [
            .init(id: "profile", name: "get_health_profile", inputJSON: "{}")])]
        try await session.run(engine)
        try #require(session.requests.count == 2)
        let bounded = !session.lastBodyContains("LongMarker") && session.lastBodyContains("size limit")
        #expect(bounded)
        let batches = try pairedBatches(session.requests[1])
        #expect(batches == [["profile"]])
    }

    @Test func failedDispatchAndCancellationRestoreOnlyCompletedHistory() async throws {
        let session = SyntheticChatSession()
        let engine = session.makeEngine()
        try await session.run(engine, "Checkpoint")
        session.duringExchange = { throw URLError(.timedOut) }
        try await session.run(engine, "Failed")
        #expect(session.requests.count == 2)
        #expect(session.ledger.entries.last?.status == .unconfirmed)
        session.duringExchange = { [weak session] in session?.coordinator.setBackgrounded(true) }
        try await session.run(engine, "Interrupted")
        #expect(session.requests.count == 3)
        #expect(session.ledger.entries.last?.status == .unconfirmed)
        session.coordinator.setBackgrounded(false)
        session.duringExchange = nil
        let cancelled = try #require(engine.send("Cancelled"))
        cancelled.cancel()
        await cancelled.value
        #expect(session.requests.count == 3 && session.ledger.entries.count == 3)
        try await session.run(engine, "Fresh")
        let restored = session.lastBodyContains("Checkpoint") && session.lastBodyContains("Fresh")
            && !session.lastBodyContains("Failed") && !session.lastBodyContains("Interrupted")
            && !session.lastBodyContains("Cancelled")
        #expect(restored)
    }

    @Test func oversizedArgumentsCannotCreateADraft() async throws {
        let session = SyntheticChatSession()
        let engine = session.makeEngine()
        // Valid and otherwise actionable after JSON parsing. The raw argument
        // bytes alone must prevent execution.
        let input = #"{"description":"Draft"}"# + String(repeating: " ", count: 16_384)
        session.replies = [.init(text: "", toolCalls: [
            .init(id: "large", name: "propose_meal", inputJSON: input)])]
        try await session.run(engine)
        try #require(session.requests.count == 2)
        let batches = try pairedBatches(session.requests[1])
        #expect(batches == [["large"]])
        let denied = session.lastBodyContains("input is too large")
        #expect(denied)
        #expect(engine.items.count == 2)
        #expect(try session.context.fetchCount(FetchDescriptor<Meal>()) == 0)
    }

    @Test func roundCeilingDoesNotExecuteLastBatchOrReplayIt() async throws {
        let session = SyntheticChatSession()
        let engine = session.makeEngine()
        session.replies = (1...8).map { index in
            ChatReply(text: "", toolCalls: [.init(id: "m\(index)", name: "propose_meal",
                                                  inputJSON: #"{"description":"Draft"}"#)])
        }
        try await session.run(engine)
        #expect(engine.errorMessage != nil)
        #expect(engine.items.count == 8) // user and seven pending drafts
        #expect(try session.context.fetchCount(FetchDescriptor<Meal>()) == 0)
        #expect(session.requests.count == 8 && session.ledger.entries.count == 8)
        try await session.run(engine)
        let count = session.requests.last?.turns.count
        #expect(count == 1)
    }

    @Test func offlineDraftReconnectAndClearRequireNewExplicitSend() async throws {
        let session = SyntheticChatSession()
        let engine = session.makeEngine()
        let grant = try #require(session.grant)
        try await session.run(engine, "BeforeClear")
        engine.updateNetwork(false)
        engine.draft = "Unsent"
        engine.sendDraft(to: grant)
        engine.updateNetwork(true)
        #expect(session.requests.count == 1 && session.ledger.entries.count == 1)
        #expect(engine.draft.count == 6)
        try await session.run(engine, "Separate")
        let priorOnly = session.lastBodyContains("BeforeClear") && !session.lastBodyContains("Unsent")
        #expect(priorOnly)
        engine.clearConversation()
        #expect(engine.draft.isEmpty && engine.items.isEmpty)
        try await session.run(engine)
        let count = session.requests.last?.turns.count
        #expect(count == 1)
    }
}
#endif
