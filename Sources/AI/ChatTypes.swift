import Foundation

// Value types for the tool-use chat loop. Everything is Sendable and string-based:
// tool inputs/schemas stay raw JSON strings so the JSONSerialization-based client
// owns all wire-format concerns and these types stay provider-agnostic.

enum ChatRole: String, Sendable {
    case user
    case assistant
}

/// One tool invocation requested by the model.
struct ChatToolCall: Sendable, Equatable {
    let id: String
    let name: String
    /// The tool input as a raw JSON object string.
    let inputJSON: String
    var providerMetadataJSON: String? = nil
}

/// One content block within a turn.
enum ChatContent: Sendable, Equatable {
    case text(String)
    case toolUse(ChatToolCall)
    case toolResult(toolUseID: String, text: String)
}

/// One message in the conversation history sent to the API.
struct ChatTurn: Sendable, Equatable {
    let role: ChatRole
    let content: [ChatContent]
    var providerMetadataJSON: String? = nil
}

/// A tool the model may call. `inputSchemaJSON` is a raw JSON Schema object string.
struct ChatToolDef: Sendable, Equatable {
    let name: String
    let description: String
    let inputSchemaJSON: String
}

/// One assistant turn as parsed from the API: concatenated text plus any tool calls.
struct ChatReply: Sendable, Equatable {
    let text: String
    let toolCalls: [ChatToolCall]
    var providerMetadataJSON: String? = nil
}

private extension ChatReply {
    var turn: ChatTurn {
        var content: [ChatContent] = text.isEmpty ? [] : [.text(text)]
        content.append(contentsOf: toolCalls.map(ChatContent.toolUse))
        return ChatTurn(role: .assistant, content: content, providerMetadataJSON: providerMetadataJSON)
    }
}

/// A real user request followed only by paired assistant calls and tool results.
/// Tool result turns also use the user role, so roles alone cannot delimit history.
struct ChatExchange: Sendable {
    let userText: String
    private var rounds: [ToolRound] = []

    init(userText: String) { self.userText = userText }

    private struct ToolRound: Sendable {
        let reply: ChatReply
        let results: [String]
    }

    mutating func append(_ reply: ChatReply, results: [String]) throws {
        guard !results.isEmpty, results.count == reply.toolCalls.count else {
            throw AIClientError.incompleteReply
        }
        rounds.append(ToolRound(reply: reply, results: results))
    }

    var turns: [ChatTurn] {
        var turns = [ChatTurn(role: .user, content: [.text(userText)])]
        for round in rounds {
            turns.append(round.reply.turn)
            let batch = zip(round.reply.toolCalls, round.results).map { call, result in
                ChatContent.toolResult(toolUseID: call.id, text: result)
            }
            turns.append(ChatTurn(role: .user, content: batch))
        }
        return turns
    }

    struct Completed: Sendable {
        let exchange: ChatExchange
        let final: ChatReply

        init(_ exchange: ChatExchange, final: ChatReply) throws {
            guard final.toolCalls.isEmpty, !final.text.trimmed.isEmpty else {
                throw AIClientError.incompleteReply
            }
            self.exchange = exchange
            self.final = final
        }

        var turns: [ChatTurn] { exchange.turns + [final.turn] }
    }
}

/// The body measured by the window is the body the live transport sends.
struct NellChatRequest: Sendable {
    static let maxTokens = 2048
    let grant: NellAIConsent
    let turns: [ChatTurn]
    let tools: [ChatToolDef]
    let system: String
    let body: Data

    init(grant: NellAIConsent, turns: [ChatTurn], tools: [ChatToolDef], system: String) throws {
        self.grant = grant
        self.turns = turns
        self.tools = tools.filter { NellCoachToolPolicy.allows($0.name, groups: grant.groups) }
        self.system = system
        body = try NellAIWire.body(provider: grant.provider, model: grant.provider.coachModel,
                                   maxTokens: Self.maxTokens, turns: turns, tools: self.tools, system: system)
        guard body.count <= NellAIWire.maxRequestBytes else { throw AIClientError.requestTooLarge }
        guard !NellAIWire.containsLikelySecret(body) else { throw AIClientError.likelySecretInContent }
    }
}

/// Each send works on a copy. Only a successful final reply commits eviction.
struct NellChatWindow: Sendable {
    static let priorLimit = 4
    private var prior: [ChatExchange.Completed] = []

    mutating func commit(_ exchange: ChatExchange.Completed) {
        prior.append(exchange)
        if prior.count > Self.priorLimit { prior.removeFirst() }
    }

    mutating func prepare(_ current: ChatExchange, grant: NellAIConsent,
                          tools: [ChatToolDef], system: String) throws -> NellChatRequest {
        let active = current.turns
        while true {
            do {
                return try NellChatRequest(grant: grant, turns: prior.flatMap(\.turns) + active,
                                           tools: tools, system: system)
            } catch AIClientError.requestTooLarge where !prior.isEmpty {
                prior.removeFirst()
            }
        }
    }
}
