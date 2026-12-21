import Foundation

/// Shared, testable request lifecycle. Real transport supplies a protected
/// ledger and explicit authorization checks; tests supply synthetic closures.
/// No credentials are needed to exercise cost and revocation behavior.
@MainActor
enum NellAIRequestLifecycle {
    nonisolated static let maxResponseBytes = 1_048_576

    nonisolated static func estimate(body: Data, provider: NellAIProvider,
                                     model: String, maxTokens: Int) throws -> Int64 {
        guard body.count <= NellAIWire.maxRequestBytes else { throw AIClientError.requestTooLarge }
        guard !NellAIWire.containsLikelySecret(body) else { throw AIClientError.likelySecretInContent }
        guard let price = NellAIPrice.rate(provider: provider, model: model),
              let reserve = price.microUSD(inputTokens: body.count + 1024, outputTokens: maxTokens) else {
            throw AIClientError.requestTooLarge
        }
        return reserve
    }

    static func perform(
        request: URLRequest, provider: NellAIProvider, model: String,
        operation: NellAIOperation, estimate: Int64,
        validate: () throws -> Void,
        reserve: () throws -> UUID,
        settle: (UUID, NellAITokens?) throws -> Void,
        exchange: (URLRequest) async throws -> NellAIHTTPResult
    ) async throws -> ChatReply {
        guard estimate > 0, NellAIPrice.rate(provider: provider, model: model) != nil,
              request.url == provider.endpoint else { throw AIClientError.invalidRequest }
        try validate()
        let id = try reserve()
        do {
            try validate()
        } catch {
            // No dispatch attempted. Explicitly record zero provider tokens.
            try settle(id, .init(input: 0, output: 0, cacheWrites: 0))
            throw error
        }

        let result: NellAIHTTPResult
        do {
            result = try await exchange(request)
        } catch {
            // Timeout/cancel/transport failure can still be billed.
            try settle(id, nil)
            throw error
        }

        guard result.status == 200 else {
            try settle(id, nil)
            throw AIClientError.badResponse(statusCode: result.status, body: "")
        }
        guard result.body.count <= maxResponseBytes else {
            try settle(id, nil)
            throw AIClientError.responseTooLarge
        }
        guard let root = try? JSONSerialization.jsonObject(with: result.body) as? [String: Any] else {
            try settle(id, nil)
            throw AIClientError.decodingFailed("Invalid response shape")
        }

        // Even a truncated or revoked response may have valid billed usage.
        // Settle first, then refuse to return content under stale consent.
        let tokens = NellAITokens.parse(root, provider: provider)
        try settle(id, tokens)
        guard tokens != nil else { throw AIClientError.usageUnavailable }
        try validate()
        return try NellAIWire.reply(root, provider: provider)
    }
}
