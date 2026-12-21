import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellAIRequestLifecycleTests {
    private final class Harness {
        var ledger = NellAIUsageLedger()
        var validationCount = 0
        var denyAt: Int?
        var dispatches = 0
        var budget = 1
        var result = NellAIHTTPResult(status: 200, body: Data("""
            {"stop_reason":"end_turn","content":[{"type":"text","text":"Synthetic reply"}],
             "usage":{"input_tokens":100,"output_tokens":20}}
            """.utf8))
        var failExchange = false

        func run() async throws -> ChatReply {
            let provider = NellAIProvider.anthropic
            let model = provider.extractionModel
            return try await NellAIRequestLifecycle.perform(
                request: URLRequest(url: provider.endpoint), provider: provider,
                model: model, operation: .meal, estimate: 500,
                validate: {
                    self.validationCount += 1
                    if self.validationCount == self.denyAt { throw AIClientError.connectionChanged }
                },
                reserve: {
                    try self.ledger.reserve(provider: provider, model: model, operation: .meal,
                        estimatedMicroUSD: 500, budgetCents: self.budget)
                },
                settle: { self.ledger.settle($0, tokens: $1) },
                exchange: { _ in
                    self.dispatches += 1
                    if self.failExchange { throw URLError(.timedOut) }
                    return self.result
                })
        }
    }

    @Test func estimateUsesExactEncodedByteBoundaryAndRejectsCredentialContent() throws {
        let provider = NellAIProvider.anthropic
        func estimate(_ data: Data) throws -> Int64 {
            try NellAIRequestLifecycle.estimate(body: data, provider: provider,
                                                model: provider.coachModel, maxTokens: 2048)
        }
        let body = Data(repeating: 65, count: 65_536)
        let price = try #require(NellAIPrice.rate(provider: provider, model: provider.coachModel))
        let estimateAtLimit = try estimate(body)
        #expect(estimateAtLimit == price.microUSD(inputTokens: 65_536 + 1024, outputTokens: 2048))
        #expect(throws: AIClientError.self) { try estimate(body + Data([65])) }
        let marker = "gh" + "p_" + String(repeating: "X", count: 36)
        #expect(throws: AIClientError.self) { try estimate(Data(marker.utf8)) }
    }

    @Test func budgetDenialDoesNotDispatch() async {
        let h = Harness()
        h.budget = 0
        await #expect(throws: AIClientError.self) { try await h.run() }
        #expect(h.dispatches == 0)
        #expect(h.ledger.entries.isEmpty)
    }

    @Test func revocationAfterReservationDoesNotDispatchAndReleasesEstimate() async {
        let h = Harness()
        h.denyAt = 2
        await #expect(throws: AIClientError.self) { try await h.run() }
        #expect(h.dispatches == 0)
        #expect(h.ledger.used() == 0)
        #expect(h.ledger.entries.first?.status == .reported)
    }

    @Test func successfulResponseSettlesObservedCost() async throws {
        let h = Harness()
        let reply = try await h.run()
        #expect(reply.text == "Synthetic reply")
        #expect(h.dispatches == 1)
        #expect(h.ledger.used() == 200)
        #expect(h.ledger.entries.first?.reservedMicroUSD == 500)
        #expect(h.ledger.entries.first?.rateSnapshot == NellAIPrice(input: 1, output: 5))
    }

    @Test func revocationAfterResponseStillAccountsForTokens() async {
        let h = Harness()
        h.denyAt = 3
        await #expect(throws: AIClientError.self) { try await h.run() }
        #expect(h.dispatches == 1)
        #expect(h.ledger.used() == 200)
        #expect(h.ledger.entries.first?.status == .reported)
    }

    @Test func timeoutRetainsUnconfirmedEstimate() async {
        let h = Harness()
        h.failExchange = true
        await #expect(throws: URLError.self) { try await h.run() }
        #expect(h.ledger.used() == 500)
        #expect(h.ledger.entries.first?.status == .unconfirmed)
    }

    @Test func malformedAndOversizedResponsesRetainReservation() async {
        for data in [Data("not json".utf8), Data(repeating: 65, count: NellAIRequestLifecycle.maxResponseBytes + 1)] {
            let h = Harness()
            h.result = NellAIHTTPResult(status: 200, body: data)
            await #expect(throws: AIClientError.self) { try await h.run() }
            #expect(h.ledger.used() == 500)
            #expect(h.ledger.entries.first?.status == .unconfirmed)
        }
    }

    @Test func truncationWithReportedTokensIsStillMetered() async {
        let h = Harness()
        h.result = .init(status: 200, body: Data("""
            {"stop_reason":"max_tokens","content":[{"type":"text","text":"partial"}],
             "usage":{"input_tokens":100,"output_tokens":100}}
            """.utf8))
        await #expect(throws: AIClientError.self) { try await h.run() }
        #expect(h.ledger.used() == 600)
        #expect(h.ledger.entries.first?.status == .reported)
    }

    @Test func historicalModelsAndFrozenRatesRemainReadable() throws {
        let entry = NellAIUsageEntry(id: UUID(), date: .now, provider: .anthropic,
            model: "retired-model", operation: .coach, microUSD: 100,
            status: .reserved, reservedMicroUSD: 100,
            rateSnapshot: NellAIPrice(input: 2, output: 10))
        var ledger = NellAIUsageLedger(entries: [entry])
        #expect(ledger.isValid)
        ledger.settle(entry.id, tokens: .init(input: 100, output: 20, cacheWrites: 0))
        #expect(ledger.used() == 400)
        let decoded = try JSONDecoder().decode(NellAIUsageLedger.self, from: JSONEncoder().encode(ledger))
        #expect(decoded.isValid)
        #expect(decoded.used() == 400)
    }

    @Test func backgroundedCoordinatorRejectsExchange() async {
        let coordinator = NellAIRequestCoordinator()
        coordinator.setBackgrounded(true)
        await #expect(throws: AIClientError.self) {
            try await coordinator.exchange(URLRequest(url: NellAIProvider.anthropic.endpoint)) { _ in
                Issue.record("Background request reached transport.")
                return .init(status: 200, body: Data())
            }
        }
    }

    @Test func revocationCancelsAnAlreadyRunningExchange() async {
        let coordinator = NellAIRequestCoordinator()
        let (started, signal) = AsyncStream<Void>.makeStream()
        let task = Task {
            try await coordinator.exchange(URLRequest(url: NellAIProvider.anthropic.endpoint)) { _ in
                signal.yield(())
                signal.finish()
                try await Task.sleep(for: .seconds(2))
                return NellAIHTTPResult(status: 200, body: Data())
            }
        }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        coordinator.cancelOutstanding()
        do {
            _ = try await task.value
            Issue.record("A cancelled transport returned content.")
        } catch {
            #expect(error is CancellationError)
        }
    }
}
