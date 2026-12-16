import Foundation

/// Deterministic, offline implementation. The default everywhere until the AI is
/// deliberately switched on (M2). Runs with no API key and no network so the app is
/// fully usable offline.
struct StubAIClient: AIClient {
    func parseMeal(text: String) async throws -> MealEstimate {
        throw AIClientError.missingAPIKey
    }

    func parseWorkout(text: String) async throws -> ParsedWorkout {
        throw AIClientError.missingAPIKey
    }

    func summarizeDay(_ context: DailyContext) async throws -> DailySummaryResult {
        throw AIClientError.missingAPIKey
    }

    func ask(_ question: String, recent: [RollupSnapshot]) async throws -> String {
        "Assistant is not connected yet. You asked: \"\(question)\". "
            + "When the AI client is enabled, I'll answer using your recent data "
            + "(\(recent.count) day(s) of history available)."
    }

    func estimateMeal(image: Data) async throws -> MealEstimate {
        throw AIClientError.notImplemented
    }

    func chat(_ turns: [ChatTurn], tools: [ChatToolDef], system: String) async throws -> ChatReply {
        ChatReply(
            text: "The assistant isn't connected yet — choose an AI connection in "
                + "Settings and I'll be able to log meals and workouts from chat "
                + "and answer questions about your data.",
            toolCalls: []
        )
    }
}
