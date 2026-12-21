import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellAIConnectionTests {
    private let tool = ChatToolDef(name: "get_health_profile", description: "Synthetic fixture",
        inputSchemaJSON: "{\"type\":\"object\",\"properties\":{}}")

    @Test func fixedEndpointsAndHeaderIsolation() throws {
        for provider in NellAIProvider.allCases {
            let request = try NellAIWire.request(provider: provider, credential: "synthetic-test-key", body: Data())
            #expect(request.url == provider.endpoint)
            #expect(request.url?.scheme == "https")
            #expect(request.url?.query == nil)
            #expect(request.httpMethod == "POST")
            if provider == .anthropic {
                #expect(request.value(forHTTPHeaderField: "x-api-key") == "synthetic-test-key")
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            } else {
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-test-key")
                #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
            }
        }
        #expect(!APIKeyStore.validKey("a\nb"))
        #expect(!APIKeyStore.validKey("a b"))
        #expect(!APIKeyStore.validKey(""))
    }

    @Test func consentIsProviderSpecificRevocableAndDefaultsOffline() throws {
        let name = "nell.test.consent." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(NellAIConnection.consent(defaults: defaults) == nil)
        #expect(NellAIConnection.budgetCents(defaults: defaults) == 500)
        try NellAIConnection.authorize(.anthropic, savedContext: false, defaults: defaults)
        let first = try #require(NellAIConnection.consent(defaults: defaults))
        #expect(first.provider == .anthropic)
        #expect(!first.savedContext)
        try NellAIConnection.authorize(.openAI, savedContext: true, defaults: defaults)
        let second = try #require(NellAIConnection.consent(defaults: defaults))
        #expect(second.provider == .openAI)
        #expect(second.savedContext)
        #expect(first.revision != second.revision)
        NellAIConnection.disconnect(defaults: defaults)
        #expect(NellAIConnection.consent(defaults: defaults) == nil)
        #expect(throws: AIClientError.self) {
            try NellAIConnection.authorize(.gemini, savedContext: false, defaults: defaults)
        }
        try NellAIConnection.authorize(.gemini, savedContext: false, paidGeminiProject: true, defaults: defaults)
        #expect(NellAIConnection.consent(defaults: defaults)?.paidGeminiProject == true)
    }

    @Test func wireRoundTripForAllProvidersPreservesToolIdentity() throws {
        let call = ChatToolCall(id: "synthetic-call", name: tool.name, inputJSON: "{}")
        let turns: [ChatTurn] = [
            .init(role: .user, content: [.text("Synthetic prompt")]),
            .init(role: .assistant, content: [.toolUse(call)]),
            .init(role: .user, content: [.toolResult(toolUseID: call.id, text: "Synthetic result")])
        ]
        for provider in NellAIProvider.allCases {
            let body = try NellAIWire.body(provider: provider, model: provider.coachModel, maxTokens: 1024,
                                           turns: turns, tools: [tool], system: "Synthetic system")
            let root = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let messages = try #require(root["messages"] as? [[String: Any]])
            #expect(root["model"] as? String == provider.coachModel)
            if provider == .anthropic {
                let content = try #require(messages.last?["content"] as? [[String: Any]])
                #expect(content.first?["tool_use_id"] as? String == call.id)
                #expect(root["max_tokens"] as? Int == 1024)
            } else {
                #expect(messages.last?["role"] as? String == "tool")
                #expect(messages.last?["tool_call_id"] as? String == call.id)
                let calls = try #require(messages[messages.count - 2]["tool_calls"] as? [[String: Any]])
                #expect(calls.first?["id"] as? String == call.id)
                if provider == .openAI {
                    #expect(root["store"] as? Bool == false)
                    #expect(root["max_completion_tokens"] as? Int == 1024)
                }
            }
        }
    }

    @Test func providerResponsesAndGeminiMetadataAreParsed() throws {
        let anthropic: [String: Any] = [
            "stop_reason": "tool_use",
            "content": [["type": "tool_use", "id": "call-a", "name": tool.name, "input": [:]]],
            "usage": ["input_tokens": 200, "output_tokens": 80]
        ]
        let a = try NellAIWire.reply(anthropic, provider: .anthropic)
        #expect(a.toolCalls.first?.id == "call-a")
        #expect(NellAITokens.parse(anthropic, provider: .anthropic)?.input == 200)
        let compatible: [String: Any] = [
            "choices": [["finish_reason": "tool_calls", "message": [
                "content": NSNull(),
                "tool_calls": [["id": "call-b", "type": "function",
                                "function": ["name": tool.name, "arguments": "{}"],
                                "extra_content": ["google": ["thought_signature": "synthetic"]]]]
            ]]],
            "usage": ["prompt_tokens": 150, "completion_tokens": 50]
        ]
        let g = try NellAIWire.reply(compatible, provider: .gemini)
        let first = try #require(g.toolCalls.first)
        #expect(first.id == "call-b")
        #expect(first.providerMetadataJSON?.contains("thought_signature") == true)
        let b = try NellAIWire.body(provider: .gemini, model: NellAIProvider.gemini.coachModel, maxTokens: 512,
            turns: [.init(role: .assistant, content: [.toolUse(first)])], tools: [tool], system: "fixture")
        #expect(String(decoding: b, as: UTF8.self).contains("thought_signature"))
        #expect(NellAITokens.parse(compatible, provider: .openAI)?.output == 50)
    }

    @Test func truncatedResponsesAndMalformedArgumentsAreRejected() {
        let truncated: [String: Any] = ["choices": [["finish_reason": "length",
            "message": ["content": "partial"]]]]
        #expect(throws: AIClientError.self) { try NellAIWire.reply(truncated, provider: .openAI) }
        #expect(throws: AIClientError.self) { try NellAIWire.object("not-json") }
        #expect(throws: AIClientError.self) {
            try NellAIWire.body(provider: .anthropic, model: "unapproved-model", maxTokens: 100,
                               turns: [], tools: [], system: "")
        }
        #expect(NellAITokens.parse(["usage": ["prompt_tokens": -1, "completion_tokens": 5]], provider: .openAI) == nil)
        #expect(NellAITokens.parse(["usage": ["prompt_tokens": true, "completion_tokens": 5]], provider: .openAI) == nil)
    }

    @Test func accidentallyPastedCredentialsAreFlagged() {
        let synthetic = "sk-" + "proj-" + String(repeating: "A", count: 40)
        #expect(NellAIWire.containsLikelySecret(Data(synthetic.utf8)))
        #expect(!NellAIWire.containsLikelySecret(Data("150 g of cooked rice".utf8)))
    }

    @Test func runtimeSecretPatternsCoverReviewedCategoriesAndRespectBoundaries() {
        func blocked(_ value: String) -> Bool { NellAIWire.containsLikelySecret(Data(value.utf8)) }
        let suffix = String(repeating: "A", count: 48)
        let legacy = "sk-" + suffix
        var samples = ["sk-ant-" + "api03-" + suffix, "sk-" + "proj-" + suffix, legacy,
                       "AI" + "za" + suffix, "github_" + "pat_" + suffix]
        for kind in ["p", "o", "u", "s", "r"] { samples.append("gh" + kind + "_" + suffix) }
        for kind in ["", "RSA ", "EC ", "OPENSSH ", "ENCRYPTED "] {
            samples.append("-----BEGIN " + kind + "PRIVATE KEY-----")
        }
        samples.append("line\\n" + legacy)
        let allBlocked = samples.allSatisfy(blocked)
        #expect(allBlocked)
        let benign = ["sk-123", "prefix_" + legacy, legacy + "B", "AIza short", "ghp_example",
                      "github_pat_short", "-----BEGIN PUBLIC KEY-----", "sk-proj-training"]
        let allAllowed = !benign.contains(where: blocked)
        #expect(allAllowed)
    }

    @Test func pricingAccountsForClaudeCacheAndKnownTokenCosts() throws {
        let p = try #require(NellAIPrice.rate(provider: .anthropic, model: "claude-sonnet-4-6"))
        let root: [String: Any] = ["usage": ["input_tokens": 100, "output_tokens": 50,
            "cache_read_input_tokens": 200, "cache_creation_input_tokens": 10]]
        let tokens = try #require(NellAITokens.parse(root, provider: .anthropic))
        #expect(tokens.input == 300)
        #expect(p.microUSD(inputTokens: tokens.input, outputTokens: tokens.output, cacheWrites: tokens.cacheWrites) == 1710)
        #expect(NellAIPrice.rate(provider: .openAI, model: "claude-sonnet-4-6") == nil)
    }

    @Test func reservationsAreCountedBeforeDispatchAndOnlySettledOnce() throws {
        var ledger = NellAIUsageLedger()
        let id = try ledger.reserve(provider: .anthropic, model: "claude-haiku-4-5",
            operation: .meal, estimatedMicroUSD: 8_000, budgetCents: 1)
        #expect(ledger.used() == 8_000)
        #expect(throws: AIClientError.self) {
            try ledger.reserve(provider: .anthropic, model: "claude-haiku-4-5",
                operation: .meal, estimatedMicroUSD: 3_000, budgetCents: 1)
        }
        ledger.settle(id, tokens: .init(input: 100, output: 100, cacheWrites: 0))
        #expect(ledger.used() == 600)
        ledger.settle(id, tokens: .init(input: 1, output: 1, cacheWrites: 0))
        #expect(ledger.used() == 600)
        #expect(ledger.isValid)
    }

    @Test func ambiguousFailuresDoNotBecomeFreeAndMonthRolloverIsUTC() throws {
        var ledger = NellAIUsageLedger()
        let start = try #require(ISO8601DateFormatter().date(from: "2026-11-30T23:59:59Z"))
        let next = start.addingTimeInterval(2)
        let id = try ledger.reserve(provider: .gemini, model: "gemini-3.1-flash-lite",
            operation: .coach, estimatedMicroUSD: 2_000, budgetCents: 1, now: start)
        ledger.settle(id, tokens: nil)
        #expect(ledger.entries.first?.status == .unconfirmed)
        #expect(ledger.used(now: start) == 2_000)
        #expect(ledger.used(now: next) == 0)
        #expect(throws: AIClientError.self) {
            try ledger.reserve(provider: .gemini, model: "gemini-3.1-flash-lite",
                operation: .coach, estimatedMicroUSD: 1, budgetCents: 0, now: next)
        }
    }

    @Test func persistedLedgerKeepsInterruptedReservationsAndRejectsCorruption() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ledger.json")
        var ledger = NellAIUsageLedger()
        _ = try ledger.reserve(provider: .anthropic, model: "claude-haiku-4-5",
            operation: .connectionTest, estimatedMicroUSD: 500, budgetCents: 1)
        try JSONEncoder().encode(ledger).write(to: url)
        let store = NellAIUsageStore(fileURL: url)
        let reloaded = try store.snapshot()
        #expect(reloaded.used() == 500)
        #expect(reloaded.entries.first?.status == .reserved)
        try Data("invalid-json".utf8).write(to: url)
        #expect(throws: (any Error).self) { try store.snapshot() }
    }

    @Test func offlineExtractionDoesNotFabricateHealthValues() async {
        do {
            _ = try await StubAIClient().parseMeal(text: "synthetic meal")
            Issue.record("Offline extraction must not invent nutrition.")
        } catch {
            #expect(error is AIClientError)
        }
    }
}
