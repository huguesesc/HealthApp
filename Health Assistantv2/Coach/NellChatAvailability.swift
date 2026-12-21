import Foundation
#if DEBUG
import Network
#endif

enum NellChatAvailability: Equatable, Sendable {
    case unavailable
    case disconnected
    case paused
    case budgetReached
    case usageUnavailable
    case noNetwork
    case connected(NellAIConsent)

    var grant: NellAIConsent? {
        guard case .connected(let grant) = self else { return nil }
        return grant
    }

    var message: String {
        switch self {
        case .unavailable: return "AI is offline in this version."
        case .disconnected: return "AI is offline. No provider is connected."
        case .paused: return "AI is paused by your monthly budget."
        case .budgetReached: return "AI is paused at your monthly spending limit."
        case .usageUnavailable: return "AI is paused because usage couldn’t be verified."
        case .noNetwork: return "AI is offline. Waiting for a network connection."
        case .connected(let grant):
            return "\(grant.provider.name) · \(grant.sharingSummary)"
        }
    }
}

/// The status check is read-only. Only a user-initiated reply can enter the
/// metered transport, which still validates the full request and its cost.
@MainActor
struct NellChatService {
    let active: @MainActor () -> NellAIConsent?
    let budget: @MainActor () -> Int
    let usage: @MainActor () throws -> NellAIUsageLedger
    let send: @MainActor (NellChatRequest) async throws -> ChatReply

    static var live: Self {
        Self(active: { NellAIConnection.active },
             budget: { NellAIConnection.budgetCents() },
             usage: { try NellAIUsageStore.shared.snapshot() },
             send: { request in
                 try await NellAITransport(grant: request.grant).send(request)
             })
    }

    func availability(networkAvailable: Bool) -> NellChatAvailability {
        guard NellAIProvider.directDeveloperAccess else { return .unavailable }
        guard let grant = active() else { return .disconnected }
        let cents = budget()
        guard cents > 0 else { return .paused }
        guard networkAvailable else { return .noNetwork }
        guard let ledger = try? usage(), ledger.entries.count < 50_000 else { return .usageUnavailable }
        guard ledger.used() < Int64(min(cents, 10_000)) * 10_000 else { return .budgetReached }
        return .connected(grant)
    }
}

extension NellChatService {
    /// Keep the turn-level client seam for callers that do not inspect wire bytes.
    init(active: @escaping @MainActor () -> NellAIConsent?,
         budget: @escaping @MainActor () -> Int,
         usage: @escaping @MainActor () throws -> NellAIUsageLedger,
         reply: @escaping @MainActor (NellAIConsent, [ChatTurn], [ChatToolDef], String) async throws -> ChatReply) {
        self.init(active: active, budget: budget, usage: usage, send: { request in
            try await reply(request.grant, request.turns, request.tools, request.system)
        })
    }
}

#if DEBUG
/// Passive system path updates only. No reachability request or provider probe.
final class NellChatPathObserver {
    private let monitor = NWPathMonitor()

    init(update: @escaping @MainActor @Sendable (Bool) -> Void) {
        monitor.pathUpdateHandler = { path in
            let available = path.status == .satisfied
            Task { @MainActor in update(available) }
        }
        monitor.start(queue: .main)
    }

    deinit { monitor.cancel() }
}
#endif
