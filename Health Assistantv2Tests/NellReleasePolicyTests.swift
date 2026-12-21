import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellReleasePolicyTests {
    @Test func distributionBuildCannotEnableDeveloperConnections() throws {
        #if DEBUG
        #expect(NellAIProvider.directDeveloperAccess)
        #else
        #expect(!NellAIProvider.directDeveloperAccess)
        let suite = "nell.test.release." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(throws: AIClientError.self) {
            try NellAIConnection.authorize(.anthropic, savedContext: true, defaults: defaults)
        }
        #expect(NellAIConnection.consent(defaults: defaults) == nil)
        let priorGrant = NellAIConsent(provider: .anthropic, revision: UUID(), savedContext: true, version: 1)
        defaults.set(try JSONEncoder().encode(priorGrant), forKey: NellAIConnection.consentKey)
        #expect(NellAIConnection.consent(defaults: defaults) == priorGrant)
        let service = NellChatService(
            active: {
                Issue.record("Release checked developer credentials.")
                return priorGrant
            },
            budget: { 500 },
            usage: {
                Issue.record("Release read the usage ledger.")
                return NellAIUsageLedger()
            },
            reply: { _, _, _, _ in
                Issue.record("Release attempted a chat request.")
                throw AIClientError.developmentOnly
            }
        )
        #expect(service.availability(networkAvailable: true) == .unavailable)
        #expect(NellAIConnection.active == nil)
        #expect(AIClientFactory.makeDefault() is StubAIClient)
        #endif
    }

    @Test func distributionTransportRejectsEvenAnExplicitSyntheticGrant() async throws {
        #if DEBUG
        #expect(NellAIProvider.directDeveloperAccess)
        #else
        let grant = NellAIConsent(provider: .anthropic, revision: UUID(),
                                  savedContext: true, version: 1)
        let transport = NellAITransport(grant: grant)
        do {
            _ = try await transport.send(model: grant.provider.extractionModel, maxTokens: 32,
                operation: .connectionTest, system: "Synthetic only", turns: [])
            Issue.record("Release transport did not fail closed.")
        } catch AIClientError.developmentOnly {
            // Expected: rejected before any key lookup, ledger mutation or HTTP.
        } catch {
            Issue.record("Release transport failed for the wrong reason.")
        }
        let chat = try NellChatRequest(grant: grant, turns: ChatExchange(userText: "Synthetic").turns,
                                       tools: [], system: "Synthetic")
        do {
            _ = try await transport.send(chat)
            Issue.record("Release dispatched a prepared chat.")
        } catch AIClientError.developmentOnly {
            // The prepared-body overload must pass the same distribution gate.
        } catch {
            Issue.record("Release prepared chat failed for the wrong reason.")
        }
        #endif
    }
}
