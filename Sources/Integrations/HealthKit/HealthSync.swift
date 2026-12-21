import Foundation
import Observation

/// Keep coverage, never the values or raw samples, for the current app session.
/// After relaunch (or a failed refresh) saved values have unknown freshness.
struct HealthSyncReceipt: Equatable, Sendable {
    let asOf: Date
    let dayCount: Int
    var outcomes: [HealthMetric: HealthReadOutcome] = [:]
    var observed: [Date: Set<HealthMetric>] = [:]

    var summary: String {
        let count = outcomes.values.filter { $0 == .records }.count
        if count == 0 {
            return outcomes.values.allSatisfy { $0 == .empty }
                ? "No readable records. Data may be missing or access limited."
                : "No records imported. Some types could not be read."
        }
        let status = count == outcomes.count ? "Records available" : "Partial results"
        let window = dayCount == 1 ? "one day" : "\(dayCount) days"
        return "\(status) for \(count) of \(outcomes.count) types over \(window) · "
            + asOf.formatted(date: .abbreviated, time: .shortened)
    }
}

struct HealthSyncBatch: Sendable {
    var receipt: HealthSyncReceipt
    private var days: [Date: HealthKitDailyImport] = [:]
    var imports: [HealthKitDailyImport] { days.values.sorted { $0.date < $1.date } }

    init(asOf: Date, dayCount: Int = 30) {
        receipt = HealthSyncReceipt(asOf: asOf, dayCount: dayCount)
    }

    mutating func merge(_ readings: HealthReadings, for metric: HealthMetric, from start: Date, calendar: Calendar) {
        let end = receipt.asOf
        var outcome = HealthReadOutcome.empty
        switch readings {
        case .workouts(let workouts):
            let inRange = workouts.filter { $0.start >= start && $0.start <= end }
            for (day, summaries) in HealthWorkout.summaries(inRange, calendar: calendar) {
                var daily = days[day] ?? HealthKitDailyImport(date: day, calendar: calendar)
                daily.workoutCount = summaries.count
                daily.workoutSummary = summaries.prefix(3).joined(separator: "; ")
                days[day] = daily
                receipt.observed[day, default: []].insert(.workouts)
                outcome = .records
            }
        case .asleep(let intervals):
            let hours = HealthSleepAggregation.hours(intervals.filter { $0.end <= end }, calendar: calendar)
            merge(.quantities(hours), for: .sleep, from: start, calendar: calendar)
            return
        case .quantities(let values):
            for (date, value) in values where date >= start && date <= end {
                let day = calendar.startOfDay(for: date)
                var daily = days[day] ?? HealthKitDailyImport(date: day, calendar: calendar)
                guard daily.record(value, for: metric) else {
                    if outcome == .empty { outcome = .failed }
                    continue
                }
                days[day] = daily
                receipt.observed[day, default: []].insert(metric)
                outcome = .records
            }
        }
        receipt.outcomes[metric] = outcome
    }
}

@MainActor
extension HealthKitQuerying {
    func fetchDailyImports(days: Int = 30, asOf end: Date = .now, calendar: Calendar = .current) async throws -> HealthSyncBatch {
        guard isAvailable else { throw HealthKitServiceError.unavailable }
        let today = calendar.startOfDay(for: end)
        let dayCount = min(max(days, 1), 60)
        let start = calendar.date(byAdding: .day, value: 1 - dayCount, to: today) ?? today
        var batch = HealthSyncBatch(asOf: end, dayCount: dayCount)
        for metric in HealthMetric.allCases {
            try Task.checkCancellation()
            do {
                let readings = try await read(metric, from: start, to: end, calendar: calendar)
                batch.merge(readings, for: metric, from: start, calendar: calendar)
            } catch let error as HealthKitServiceError {
                switch error {
                case .unreadable: batch.receipt.outcomes[metric] = .unreadable
                case .missingType, .unavailable: batch.receipt.outcomes[metric] = .unavailable
                case .requestFailed: batch.receipt.outcomes[metric] = .failed
                }
            } catch {
                batch.receipt.outcomes[metric] = .failed
            }
        }
        try Task.checkCancellation()
        return batch
    }
}

@MainActor
@Observable
final class HealthSync {
    static let shared = HealthSync(queries: HealthKitService())

    enum State: Equatable {
        case idle, requesting, requested, syncing, unavailable, requestFailed, saveFailed
        case finished(HealthSyncReceipt)
        case removed, removalFailed
    }

    private let queries: any HealthKitQuerying
    private let generation: @MainActor () -> UUID
    private(set) var state = State.idle
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var currentTask: Task<Void, Never>?

    init(queries: any HealthKitQuerying, generation: @escaping @MainActor () -> UUID = { NellLocalDataGeneration.current }) {
        self.queries = queries
        self.generation = generation
    }

    var isAvailable: Bool { queries.isAvailable }
    var busy: Bool { state == .requesting || state == .syncing }

    var message: String {
        if !isAvailable && state != .removed && state != .removalFailed {
            return "Apple Health unavailable. You can still log manually."
        }
        switch state {
        case .idle: return "No sync this session. Saved copies may be out of date."
        case .requesting: return "Requesting permissions…"
        case .requested: return "Permissions requested. Sync to see which records are readable."
        case .syncing: return "Checking the last 30 days…"
        case .unavailable: return "Apple Health unavailable. You can still log manually."
        case .requestFailed: return "Couldn’t request permissions. Check the Health app and try again."
        case .saveFailed: return "Couldn’t save the import. Previous records were kept. Try again."
        case .finished(let receipt): return receipt.summary
        case .removed: return "Removed local Apple Health imports."
        case .removalFailed: return "Couldn’t remove local imports. Try again."
        }
    }

    func detail(for metric: HealthMetric, day: Date) -> String {
        guard isAvailable, case .finished(let receipt) = state, receipt.observed[day]?.contains(metric) == true else {
            return "Apple Health · saved copy, may be stale"
        }
        return "Apple Health · synced \(receipt.asOf.formatted(date: .abbreviated, time: .shortened))"
    }

    /// Capture the reset fence synchronously at the tap, before scheduling any work.
    /// All windows share one coordinator. Cancellation invalidates even a callback
    /// that HealthKit delivers after a newer sync, reset or local removal.
    @discardableResult
    func start(repository: HealthDataRepository? = nil, asOf: Date = .now) -> Task<Void, Never> {
        currentTask?.cancel()
        let original = generation()
        let id = UUID()
        requestID = id
        state = .requesting
        let task = Task { @MainActor in
            @MainActor func isCurrent() -> Bool {
                self.requestID == id && !Task.isCancelled && self.generation() == original
            }
            defer {
                if requestID == id {
                    currentTask = nil
                    if !isCurrent() { state = .idle }
                }
            }
            guard isCurrent() else { return }
            guard isAvailable else { state = .unavailable; return }
            do {
                try await queries.requestAuthorization()
                guard isCurrent() else { return }
                guard let repository else { state = .requested; return }
                state = .syncing
                let batch = try await queries.fetchDailyImports(asOf: asOf, calendar: repository.calendar)
                guard isCurrent() else { return }
                do {
                    try repository.applyHealthImports(batch.imports)
                    state = .finished(batch.receipt)
                } catch {
                    state = .saveFailed
                }
            } catch {
                guard isCurrent() else { return }
                state = isAvailable ? .requestFailed : .unavailable
            }
        }
        currentTask = task
        return task
    }

    func reset() {
        requestID = UUID()
        currentTask?.cancel()
        currentTask = nil
        state = .idle
    }

    func removeImports(repository: HealthDataRepository) {
        reset()
        do {
            try repository.removeHealthImports()
            state = .removed
        } catch {
            state = .removalFailed
        }
    }
}
