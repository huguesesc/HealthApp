import Foundation

/// Common intent layer; provider-specific HTTP, usage and tool formats live in
/// NellAITransport/NellAIWire. A new connection cannot reuse an old grant.
struct NellProviderAIClient: AIClient {
    let transport: NellAITransport
    var model: String { transport.grant.provider.extractionModel }
    var chatModel: String { transport.grant.provider.coachModel }

    init(grant: NellAIConsent) { transport = NellAITransport(grant: grant) }

    func parseMeal(text: String) async throws -> MealEstimate {
        let system = """
        You estimate nutrition from a short meal description. Always treat numbers as \
        rough estimates. Respect stated weights, units and raw/cooked state. For unclear \
        quantities, state the portion assumptions; never imply exact measured values. \
        Include cooking oil, sauces and drinks only when stated or clearly label assumptions. \
        Use null for unknown amounts. Describe uncertainty in words. Respond ONLY with a JSON \
        object: {"calories":int|null,"proteinGrams":number|null,"carbsGrams":number|null,\
        "fatGrams":number|null,"uncertaintyNote":string|null}.
        """
        let json = try await sendForJSON(system: system, userText: text, operation: .meal)
        return try decode(MealEstimate.self, from: json)
    }

    func parseWorkout(text: String) async throws -> ParsedWorkout {
        let system = """
        You convert a natural-language workout description into structured data. \
        Respond ONLY with a JSON object: {"type":string,"perceivedEffort":int|null,\
        "durationMinutes":int|null,"sets":[{"exerciseName":string,"reps":int,"weightKilograms":number|null}]}. \
        Only extract stated facts. Use null for unknown duration, effort or load. \
        Never invent repetitions. If a set lacks a name or positive rep count, \
        leave it out and return an empty array if no sets are specified.
        """
        let json = try await sendForJSON(system: system, userText: text, operation: .workout)
        return try decode(ParsedWorkout.self, from: json)
    }

    func summarizeDay(_ context: DailyContext) async throws -> DailySummaryResult {
        let system = """
        You are a supportive personal wellness assistant. You are NOT a doctor and do \
        not diagnose. Write a 3–5 sentence summary of the user's day that connects \
        the data: comment on the food actually eaten (calorie/macro balance when the \
        numbers are there), the workout and Apple Health activity when present, how \
        it fits with sleep and energy, and call any streak a logging streak. \
        Totals cover recorded values only. Never infer missing intake. End \
        with one small, concrete, gentle suggestion for tomorrow. Use hedged language. \
        Avoid medical claims, extreme diet advice, or unsafe workout advice.
        """
        let userText = "Here is today's data as JSON:\n" + encodeToString(context)
        let text = try await sendForText(system: system, userText: userText, operation: .summary)
        return DailySummaryResult(text: text, modelUsed: model)
    }

    func ask(_ question: String, recent: [RollupSnapshot]) async throws -> String {
        guard transport.grant.savedContext else { throw AIClientError.contextNotAuthorized }
        let system = """
        You are a supportive personal wellness assistant with access to the user's \
        recent daily summaries. You are NOT a doctor and do not diagnose. Connect \
        information across sleep, food, workouts, Apple Health activity and habits. \
        Use hedged language and avoid medical claims, extreme diet advice, or unsafe \
        workout advice. Keep answers concise.
        """
        let history = encodeToString(recent)
        let userText = "Recent daily history as JSON:\n\(history)\n\nQuestion: \(question)"
        return try await sendForText(system: system, userText: userText, operation: .coach)
    }

    func estimateMeal(image: Data) async throws -> MealEstimate {
        throw AIClientError.notImplemented
    }

    func chat(_ turns: [ChatTurn], tools: [ChatToolDef], system: String) async throws -> ChatReply {
        let allowedTools = tools.filter {
            NellCoachToolPolicy.allows($0.name, savedContext: transport.grant.savedContext)
        }
        return try await transport.send(model: chatModel, maxTokens: 2048, operation: .coach,
            system: system, turns: turns, tools: allowedTools)
    }

    private func sendForText(system: String, userText: String, operation: NellAIOperation) async throws -> String {
        let reply = try await transport.send(model: model, maxTokens: 1024, operation: operation,
            system: system, turns: [.init(role: .user, content: [.text(userText)])])
        guard reply.toolCalls.isEmpty else { throw AIClientError.incompleteReply }
        return reply.text
    }

    /// Haiku occasionally wraps otherwise valid JSON in Markdown fences or a brief
    /// sentence. Extract the first balanced JSON object instead of decoding the raw
    /// response text verbatim.
    private func sendForJSON(system: String, userText: String, operation: NellAIOperation) async throws -> Data {
        let text = try await sendForText(system: system, userText: userText, operation: operation)
        let candidate = try extractJSONObject(from: text)
        guard JSONSerialization.isValidJSONObject(
            try JSONSerialization.jsonObject(with: Data(candidate.utf8))
        ) else {
            throw AIClientError.decodingFailed("response did not contain a valid JSON object")
        }
        return Data(candidate.utf8)
    }

    private func extractJSONObject(from text: String) throws -> String {
        guard let start = text.firstIndex(of: "{") else {
            throw AIClientError.decodingFailed("no JSON object found")
        }

        var depth = 0
        var inString = false
        var escaping = false

        for index in text.indices[start...] {
            let character = text[index]

            if inString {
                if escaping {
                    escaping = false
                } else if character == "\\" {
                    escaping = true
                } else if character == "\"" {
                    inString = false
                }
                continue
            }

            if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(text[start...index])
                }
            }
        }

        throw AIClientError.decodingFailed("unterminated JSON object")
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AIClientError.decodingFailed("Structured response did not match the expected schema")
        }
    }

    private func encodeToString<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .formatted(Calendar.current.reportingDateFormatter)
        guard let data = try? encoder.encode(value),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }
}
