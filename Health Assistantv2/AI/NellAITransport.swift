import Foundation

/// Provider-specific wire formats. All request bodies and response shapes are
/// independently testable with synthetic fixtures and no API keys.
enum NellAIWire {
    static func object(_ json: String) throws -> [String: Any] {
        guard let value = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw AIClientError.decodingFailed("Invalid tool object")
        }
        return value
    }

    static func json(_ value: Any) throws -> String {
        guard JSONSerialization.isValidJSONObject(value) else {
            throw AIClientError.decodingFailed("Invalid tool JSON")
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    static func body(provider: NellAIProvider, model: String, maxTokens: Int,
                     turns: [ChatTurn], tools: [ChatToolDef], system: String) throws -> Data {
        guard NellAIPrice.rate(provider: provider, model: model) != nil,
              (1...4096).contains(maxTokens) else { throw AIClientError.invalidRequest }
        var result: [String: Any] = ["model": model]
        if provider == .anthropic {
            result["max_tokens"] = maxTokens
            result["system"] = system
            result["messages"] = try turns.map { turn -> [String: Any] in
                let content = try turn.content.map { block -> [String: Any] in
                    switch block {
                    case .text(let text): return ["type": "text", "text": text]
                    case .toolUse(let call):
                        return ["type": "tool_use", "id": call.id, "name": call.name,
                                "input": try object(call.inputJSON)]
                    case .toolResult(let id, let text):
                        return ["type": "tool_result", "tool_use_id": id, "content": text]
                    }
                }
                return ["role": turn.role.rawValue, "content": content]
            }
            if !tools.isEmpty {
                result["tools"] = try tools.map {
                    ["name": $0.name, "description": $0.description, "input_schema": try object($0.inputSchemaJSON)] as [String: Any]
                }
            }
        } else {
            var messages: [[String: Any]] = [["role": "system", "content": system]]
            for turn in turns {
                var texts: [String] = []
                var calls: [[String: Any]] = []
                var toolResults: [[String: Any]] = []
                for block in turn.content {
                    switch block {
                    case .text(let text): texts.append(text)
                    case .toolUse(let call):
                        _ = try object(call.inputJSON)
                        var encoded: [String: Any] = ["id": call.id, "type": "function",
                            "function": ["name": call.name, "arguments": call.inputJSON]]
                        if provider == .gemini, let metadata = call.providerMetadataJSON {
                            encoded["extra_content"] = try object(metadata)
                        }
                        calls.append(encoded)
                    case .toolResult(let id, let text):
                        toolResults.append(["role": "tool", "tool_call_id": id, "content": text])
                    }
                }
                if !texts.isEmpty || !calls.isEmpty {
                    var message: [String: Any] = ["role": turn.role.rawValue,
                                                  "content": texts.isEmpty ? NSNull() : texts.joined(separator: "\n") as Any]
                    if !calls.isEmpty { message["tool_calls"] = calls }
                    if provider == .gemini, let metadata = turn.providerMetadataJSON {
                        message["extra_content"] = try object(metadata)
                    }
                    messages.append(message)
                }
                messages.append(contentsOf: toolResults)
            }
            result["messages"] = messages
            if provider == .openAI {
                result["max_completion_tokens"] = maxTokens
                result["reasoning_effort"] = "low"
                result["store"] = false
            } else {
                result["max_tokens"] = maxTokens
                result["reasoning_effort"] = "minimal"
            }
            if !tools.isEmpty {
                result["tools"] = try tools.map {
                    ["type": "function", "function": ["name": $0.name, "description": $0.description,
                                                      "parameters": try object($0.inputSchemaJSON)]] as [String: Any]
                }
                result["tool_choice"] = "auto"
            }
        }
        return try JSONSerialization.data(withJSONObject: result)
    }

    static func request(provider: NellAIProvider, credential: String, body: Data) throws -> URLRequest {
        guard APIKeyStore.validKey(credential) else { throw AIClientError.invalidCredential }
        var request = URLRequest(url: provider.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if provider == .anthropic {
            request.setValue(credential, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        return request
    }

    /// Reject likely API credentials accidentally pasted into Coach or a log.
    /// This is deliberately limited to recognizable patterns, not a DLP promise.
    static func containsLikelySecret(_ body: Data) -> Bool {
        guard let text = String(data: body, encoding: .utf8) else { return true }
        return text.range(of: #"(sk-ant-api[0-9]+-[A-Za-z0-9_-]{30,}|sk-proj-[A-Za-z0-9_-]{30,}|AIza[A-Za-z0-9_-]{35})"#,
                          options: .regularExpression) != nil
    }

    static func reply(_ root: [String: Any], provider: NellAIProvider) throws -> ChatReply {
        var text = ""
        var calls: [ChatToolCall] = []
        var metadata: String?
        if provider == .anthropic {
            guard let content = root["content"] as? [[String: Any]],
                  let stop = root["stop_reason"] as? String,
                  ["end_turn", "tool_use", "stop_sequence"].contains(stop) else {
                throw AIClientError.incompleteReply
            }
            for block in content {
                switch block["type"] as? String {
                case "text": text += block["text"] as? String ?? ""
                case "tool_use":
                    guard let id = block["id"] as? String, let name = block["name"] as? String,
                          let input = block["input"] as? [String: Any] else { throw AIClientError.incompleteReply }
                    calls.append(.init(id: id, name: name, inputJSON: try json(input)))
                default: continue
                }
            }
            if stop == "tool_use" && calls.isEmpty { throw AIClientError.incompleteReply }
        } else {
            guard let choices = root["choices"] as? [[String: Any]], let choice = choices.first,
                  let finish = choice["finish_reason"] as? String,
                  ["stop", "tool_calls"].contains(finish),
                  let message = choice["message"] as? [String: Any] else {
                throw AIClientError.incompleteReply
            }
            text = message["content"] as? String ?? ""
            if provider == .gemini, let extra = message["extra_content"] as? [String: Any] {
                metadata = try json(extra)
            }
            for call in message["tool_calls"] as? [[String: Any]] ?? [] {
                guard let id = call["id"] as? String, let f = call["function"] as? [String: Any],
                      let name = f["name"] as? String, let args = f["arguments"] as? String else {
                    throw AIClientError.incompleteReply
                }
                _ = try object(args)
                let extra: String?
                if provider == .gemini, let value = call["extra_content"] as? [String: Any] { extra = try json(value) }
                else { extra = nil }
                calls.append(.init(id: id, name: name, inputJSON: args, providerMetadataJSON: extra))
            }
            if finish == "tool_calls" && calls.isEmpty { throw AIClientError.incompleteReply }
        }
        guard calls.count <= 8, Set(calls.map(\.id)).count == calls.count,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !calls.isEmpty else {
            throw AIClientError.incompleteReply
        }
        return ChatReply(text: text, toolCalls: calls, providerMetadataJSON: metadata)
    }
}

private final class NellAIRejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Only the explicitly selected provider receives the request. No fallback,
/// automatic retries, persistent cookies/cache, raw error logging or redirects.
struct NellAITransport {
    let grant: NellAIConsent
    private let session: URLSession

    private static let privateSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 90
        return URLSession(configuration: configuration, delegate: NellAIRejectRedirects(), delegateQueue: nil)
    }()

    init(grant: NellAIConsent, session: URLSession? = nil) {
        self.grant = grant
        self.session = session ?? Self.privateSession
    }

    func send(model: String, maxTokens: Int, operation: NellAIOperation, system: String,
              turns: [ChatTurn], tools: [ChatToolDef] = []) async throws -> ChatReply {
        guard NellAIProvider.directDeveloperAccess else { throw AIClientError.developmentOnly }
        #if DEBUG
        // Screenshot tests are synthetic and must never reach live services.
        guard !NellScreenshotDemo.isActive else { throw AIClientError.developmentOnly }
        #endif
        try Task.checkCancellation()
        guard NellAIConnection.consent() == grant else { throw AIClientError.connectionChanged }
        guard let key = APIKeyStore.read(provider: grant.provider) else { throw AIClientError.missingAPIKey }
        if operation == .summary && !grant.savedContext { throw AIClientError.contextNotAuthorized }

        let body = try NellAIWire.body(provider: grant.provider, model: model, maxTokens: maxTokens,
                                      turns: turns, tools: tools, system: system)
        guard !NellAIWire.containsLikelySecret(body) else { throw AIClientError.likelySecretInContent }
        guard body.count <= 65_536,
              let price = NellAIPrice.rate(provider: grant.provider, model: model),
              let reserve = price.microUSD(inputTokens: body.count + 1024, outputTokens: maxTokens) else {
            throw AIClientError.requestTooLarge
        }
        let request = try NellAIWire.request(provider: grant.provider, credential: key, body: body)
        // This is a conservative estimate, not the provider's tokenizer or
        // an enforceable provider account limit. Persist it before any request.
        let id = try await NellAIUsageStore.shared.reserve(provider: grant.provider, model: model,
            operation: operation, estimatedMicroUSD: reserve)

        guard !Task.isCancelled, NellAIConnection.consent() == grant,
              APIKeyStore.read(provider: grant.provider) == key else {
            // Nothing was dispatched. Release with explicit zero usage.
            try await NellAIUsageStore.shared.settle(id, tokens: .init(input: 0, output: 0, cacheWrites: 0))
            throw AIClientError.connectionChanged
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            try await NellAIUsageStore.shared.settle(id, tokens: nil)
            throw error
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200, data.count <= 1_048_576,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            try await NellAIUsageStore.shared.settle(id, tokens: nil)
            // Never retain potentially sensitive provider response bodies.
            throw AIClientError.badResponse(statusCode: status, body: "")
        }
        let tokens = NellAITokens.parse(root, provider: grant.provider)
        try await NellAIUsageStore.shared.settle(id, tokens: tokens)
        guard tokens != nil else { throw AIClientError.usageUnavailable }
        guard NellAIConnection.consent() == grant else { throw AIClientError.connectionChanged }
        return try NellAIWire.reply(root, provider: grant.provider)
    }

    func verify() async throws {
        let models = grant.provider.extractionModel == grant.provider.coachModel
            ? [grant.provider.extractionModel] : [grant.provider.extractionModel, grant.provider.coachModel]
        for model in models {
            _ = try await send(model: model, maxTokens: 256,
                operation: .connectionTest, system: "Respond with OK only.",
                turns: [.init(role: .user, content: [.text("Connection test. No personal information.")])])
        }
    }
}
