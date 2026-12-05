import Foundation

/// Offline by default. Saving a credential alone never selects a provider.
enum AIClientFactory {
    static func makeDefault() -> AIClient {
        guard let grant = NellAIConnection.active else { return StubAIClient() }
        return NellProviderAIClient(grant: grant)
    }
}
