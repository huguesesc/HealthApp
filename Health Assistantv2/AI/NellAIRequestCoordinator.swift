import Foundation

/// Owns outstanding exchanges, not their content. Consent changes and
/// backgrounding cancel transport tasks. Cancellation is not a guarantee that
/// a provider did not process or bill an already-dispatched request.
@MainActor
final class NellAIRequestCoordinator {
    static let shared = NellAIRequestCoordinator()
    private var active: [UUID: Task<NellAIHTTPResult, Error>] = [:]
    private(set) var isBackgrounded = false

    func setBackgrounded(_ value: Bool) {
        isBackgrounded = value
        if value { cancelOutstanding() }
    }

    func cancelOutstanding() {
        for task in active.values { task.cancel() }
    }

    func exchange(_ request: URLRequest,
                  using operation: @escaping (URLRequest) async throws -> NellAIHTTPResult) async throws -> NellAIHTTPResult {
        guard !isBackgrounded else { throw AIClientError.connectionChanged }
        try Task.checkCancellation()
        let id = UUID()
        let task = Task {
            try Task.checkCancellation()
            return try await operation(request)
        }
        active[id] = task
        defer { active.removeValue(forKey: id) }
        return try await withTaskCancellationHandler {
            let result = try await task.value
            try Task.checkCancellation()
            // An exchange that ignored cancellation may have received a billed
            // result; the caller will retain an unconfirmed reservation.
            guard !task.isCancelled else { throw CancellationError() }
            return result
        } onCancel: {
            task.cancel()
        }
    }
}

struct NellAIHTTPResult {
    let status: Int
    let body: Data
}
