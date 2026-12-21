import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
private final class SyntheticHealthQueries: HealthKitQuerying {
    var isAvailable = true
    var requestError: HealthKitServiceError?
    var generation = UUID()
    var requests = 0
    var reads: [HealthMetric] = []
    var data: [HealthMetric: HealthReadings] = [:]
    var failures: [HealthMetric: Error] = [:]
    var onRequest: (() async -> Void)?
    var onRead: ((HealthMetric) async -> Void)?

    func requestAuthorization() async throws {
        requests += 1
        await onRequest?()
        if let requestError { throw requestError }
    }

    func read(_ metric: HealthMetric, from start: Date, to end: Date, calendar: Calendar) async throws -> HealthReadings {
        reads.append(metric)
        let result = data[metric] ?? .quantities([:])
        let failure = failures[metric]
        await onRead?(metric)
        if let failure { throw failure }
        return result
    }
}

/// A callback that can return even after cancellation, just like a HealthKit query.
@MainActor
private final class PausedHealthRead {
    private var waiting: CheckedContinuation<Void, Never>?
    private var blocked: CheckedContinuation<Void, Never>?

    func pause() async {
        await withCheckedContinuation { continuation in
            blocked = continuation
            waiting?.resume()
            waiting = nil
        }
    }

    func waitForPause() async {
        if blocked == nil {
            await withCheckedContinuation { waiting = $0 }
        }
    }

    func resume() {
        blocked?.resume()
        blocked = nil
    }
}

@MainActor
struct NellHealthSyncTests {
    private enum Failure: Error { case synthetic }
    private let day = Date(timeIntervalSince1970: 1_704_067_200)
    private var noon: Date { day.addingTimeInterval(12 * 3600) }
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func repository() -> HealthDataRepository {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        return HealthDataRepository(context: context, calendar: calendar)
    }

    private func completeData() -> [HealthMetric: HealthReadings] {
        let walk = HealthWorkout(start: day, end: day.addingTimeInterval(1800),
                                 activity: 1, name: "Walk", minutes: 30)
        let sleep = DateInterval(start: day.addingTimeInterval(-3600), duration: 7 * 3600)
        return [
            .steps: .quantities([day: 1234]), .exercise: .quantities([day: 30]),
            .activeEnergy: .quantities([day: 250.5]), .restingHeartRate: .quantities([day: 62]),
            .sleep: .asleep([sleep, sleep]), .workouts: .workouts([walk, walk]),
            .weight: .quantities([day: 70.5]), .height: .quantities([day: 180])
        ]
    }

    private func receipt(_ sync: HealthSync) throws -> HealthSyncReceipt {
        guard case .finished(let result) = sync.state else {
            Issue.record("Expected a completed import")
            throw Failure.synthetic
        }
        return result
    }

    @Test func unavailableDoesNotRequestAccessOrBlockManualLogging() async throws {
        let repo = repository()
        let queries = SyntheticHealthQueries()
        queries.isAvailable = false
        let sync = HealthSync(queries: queries)
        await sync.start(repository: repo).value
        #expect(sync.state == .unavailable && !sync.busy)
        #expect(queries.requests == 0 && queries.reads.isEmpty)
        try repo.addWorkoutChecked(WorkoutSession(date: noon, type: "Walk"))
        #expect(repo.dailyRollup(on: noon).workouts.count == 1)
    }

    @Test func permissionRequestAloneDoesNotImplyRecordsAndEmptyQueriesDoNotCreateRows() async throws {
        let repo = repository()
        let queries = SyntheticHealthQueries()
        let sync = HealthSync(queries: queries)
        await sync.start().value
        #expect(sync.state == .requested && queries.reads.isEmpty)
        #expect(sync.message.contains("Permissions requested"))
        await sync.start(repository: repo, asOf: noon).value
        let result = try receipt(sync)
        #expect(result.outcomes.count == HealthMetric.allCases.count)
        #expect(result.outcomes.values.allSatisfy { $0 == .empty })
        #expect(result.observed.isEmpty && result.summary.contains("No readable records"))
        #expect(try repo.context.fetchCount(FetchDescriptor<DailyRollup>()) == 0)
        #expect(try repo.context.fetchCount(FetchDescriptor<BodyMetricEntry>()) == 0)
        queries.requestError = .requestFailed
        queries.reads = []
        await sync.start(repository: repo).value
        #expect(sync.state == .requestFailed && queries.reads.isEmpty)
    }

    @Test func deniedMissingAndFailedMetricsLeaveEarlierAndLaterSuccessesIntact() async throws {
        let repo = repository()
        let queries = SyntheticHealthQueries()
        queries.data = completeData()
        queries.failures = [.activeEnergy: Failure.synthetic, .sleep: HealthKitServiceError.unreadable,
                            .weight: HealthKitServiceError.missingType]
        let sync = HealthSync(queries: queries)
        await sync.start(repository: repo, asOf: noon).value
        let result = try receipt(sync)
        #expect(result.summary.contains("Partial results"))
        #expect(result.outcomes[.activeEnergy] == .failed)
        #expect(result.outcomes[.sleep] == .unreadable)
        #expect(result.outcomes[.weight] == .unavailable)
        #expect(result.outcomes[.height] == .records && result.outcomes[.steps] == .records)
        #expect(queries.reads.count == HealthMetric.allCases.count)
        let row = try #require(repo.dailyRollup(on: day).stored)
        #expect(row.healthStepCount == 1234 && row.healthExerciseMinutes == 30)
        #expect(row.healthRestingHeartRate == 62 && row.healthWorkoutCount == 1)
        #expect(row.healthSleepHours == nil && row.healthActiveEnergyKcal == nil)
        #expect(repo.latestBodyMetric()?.heightCentimeters == 180)
        #expect(repo.latestBodyMetric()?.weightKilograms == nil)
    }

    @Test func oneQueryFailureDoesNotDiscardAnyOtherType() async throws {
        let queries = SyntheticHealthQueries()
        queries.data = completeData()
        queries.failures[.workouts] = Failure.synthetic
        let result = try await queries.fetchDailyImports(days: 1, asOf: noon, calendar: calendar)
        #expect(result.receipt.outcomes[.workouts] == .failed)
        #expect(result.receipt.observed[day] == Set(HealthMetric.allCases).subtracting([.workouts]))
        let row = try #require(result.imports.first)
        #expect(row.workoutCount == nil && row.sleepHours == 7 && row.weightKilograms == 70.5)
    }

    @Test func invalidQuantitiesAndOutOfWindowDatesCannotCorruptSavedValues() async throws {
        let repo = repository()
        try repo.applyHealthImports([HealthKitDailyImport(date: day, stepCount: 123, calendar: calendar)])
        let queries = SyntheticHealthQueries()
        queries.data = [
            .steps: .quantities([day: .infinity]),
            .activeEnergy: .quantities([day: .nan]),
            .exercise: .quantities([day: 0]),
            .weight: .quantities([day: -1]),
            .height: .quantities([day.addingTimeInterval(-60 * 86_400): 170])
        ]
        let batch = try await queries.fetchDailyImports(days: 90, asOf: noon, calendar: calendar)
        #expect(batch.receipt.dayCount == 60)
        #expect(batch.receipt.outcomes[.steps] == .failed && batch.receipt.outcomes[.height] == .empty)
        try repo.applyHealthImports(batch.imports)
        let row = try #require(repo.dailyRollup(on: day).stored)
        #expect(row.healthStepCount == 123 && row.healthExerciseMinutes == 0 && row.healthActiveEnergyKcal == nil)
        #expect(repo.recentBodyMetrics().isEmpty)
    }

    @Test func revokedAccessAndSparseDaysRetainSavedValuesWithStaleLabels() async throws {
        let repo = repository()
        let queries = SyntheticHealthQueries()
        queries.data = completeData()
        let sync = HealthSync(queries: queries)
        await sync.start(repository: repo, asOf: noon).value
        let original = try receipt(sync)
        #expect(original.outcomes.values.allSatisfy { $0 == .records })
        #expect(sync.detail(for: .sleep, day: day).contains("synced"))
        let yesterday = day.addingTimeInterval(-86_400)
        queries.data = [.steps: .quantities([day: 5678]), .sleep: .asleep([DateInterval(start: yesterday, duration: 3600)])]
        queries.failures[.height] = HealthKitServiceError.unreadable
        await sync.start(repository: repo, asOf: noon).value
        #expect(sync.detail(for: .sleep, day: day).contains("stale"))
        #expect(sync.detail(for: .sleep, day: yesterday).contains("synced"))
        #expect(sync.detail(for: .height, day: day).contains("stale"))
        #expect(sync.detail(for: .steps, day: day).contains("synced"))
        queries.data = [:]
        queries.failures = [:]
        await sync.start(repository: repo, asOf: noon).value
        #expect(sync.detail(for: .steps, day: day).contains("stale"))
        let row = try #require(repo.dailyRollup(on: day).stored)
        #expect(row.healthStepCount == 5678 && row.healthSleepHours == 7)
        #expect(row.healthActiveEnergyKcal == 251 && row.healthWorkoutSummary == "Walk, 30 min")
        #expect(repo.latestBodyMetric()?.heightCentimeters == 180)
        #expect(repo.bodyMetricTrendSnapshot()?.healthImportsMayBeStale == true)
        #expect(repo.dailyRollup(on: day).snapshot.healthImportsMayBeStale == true)
        #expect(repo.todayContext(asOf: noon).healthSummary?.contains("may be stale") == true)
        let relaunched = HealthSync(queries: queries)
        #expect(relaunched.detail(for: .steps, day: day).contains("stale"))
    }

    @Test func repeatingSyncPreservesProvenanceAndRemovalKeepsManualRows() async throws {
        let repo = repository()
        try repo.addWorkoutChecked(WorkoutSession(date: day, type: "Walk", durationMinutes: 30))
        let manual = BodyMetricEntry(timestamp: day, weightKilograms: 72)
        try repo.addBodyMetricChecked(manual)
        let events = repo.recentEvents().count
        let queries = SyntheticHealthQueries()
        queries.data = completeData()
        let sync = HealthSync(queries: queries)
        await sync.start(repository: repo, asOf: noon).value
        let row = try #require(repo.dailyRollup(on: day).stored)
        row.summaryText = "Keep this"
        row.modelUsed = "Model"
        try repo.context.save()
        await sync.start(repository: repo, asOf: noon).value
        #expect(row.summaryText == "Keep this" && row.modelUsed == "Model")
        #expect(row.workoutCompleted && row.workoutType == "Walk")
        #expect(row.healthWorkoutCount == 1 && row.healthWorkoutSummary == "Walk, 30 min")
        #expect(repo.allWorkouts().count == 1 && repo.recentEvents().count == events)
        #expect(try repo.context.fetchCount(FetchDescriptor<DailyRollup>()) == 1)
        #expect(repo.recentBodyMetrics().count == 2 && manual.weightKilograms == 72)
        let imported = try #require(repo.recentBodyMetrics().first { $0.sourceRaw == BodyMetricSource.healthKit.rawValue })
        #expect(imported.weightKilograms == 70.5 && imported.heightCentimeters == 180)
        #expect(repo.bodyMetricTrendSnapshot()?.latestWeightKilograms == 72)
        queries.isAvailable = false
        sync.removeImports(repository: repo)
        #expect(sync.state == .removed && !row.hasHealthImports)
        #expect(row.summaryText == nil && row.workoutCompleted && row.workoutType == "Walk")
        #expect(repo.allWorkouts().count == 1 && repo.recentEvents().count == events)
        #expect(repo.recentBodyMetrics().map(\.id) == [manual.id])
    }

    @Test func failedCheckedWriteRestoresLiveValuesNarrativeAndNewRows() async throws {
        let repo = repository()
        let row = DailyRollup(date: day, healthStepCount: 9, healthSleepHours: 8,
                              summaryText: "Earlier", modelUsed: "Prior")
        let body = BodyMetricEntry(timestamp: day, weightKilograms: 77, source: .healthKit)
        repo.context.insert(row)
        repo.context.insert(body)
        try repo.context.save()
        let failing = HealthDataRepository(context: repo.context, calendar: calendar) { staged in
            #expect(staged.hasChanges && row.healthStepCount == 1234 && body.weightKilograms == 70.5)
            throw Failure.synthetic
        }
        let queries = SyntheticHealthQueries()
        queries.data = completeData()
        queries.data[.steps] = .quantities([day: 1234, day.addingTimeInterval(-86_400): 222])
        let sync = HealthSync(queries: queries)
        await sync.start(repository: failing, asOf: noon).value
        #expect(sync.state == .saveFailed && !repo.context.hasChanges)
        #expect(row.healthStepCount == 9 && row.healthSleepHours == 8 && row.healthWorkoutCount == nil)
        #expect(row.summaryText == "Earlier" && row.modelUsed == "Prior")
        #expect(body.weightKilograms == 77 && body.heightCentimeters == nil)
        let reader = ModelContext(repo.context.container)
        #expect(try reader.fetchCount(FetchDescriptor<DailyRollup>()) == 1)
        #expect(try reader.fetch(FetchDescriptor<DailyRollup>()).first?.healthStepCount == 9)
        #expect(try reader.fetch(FetchDescriptor<BodyMetricEntry>()).first?.weightKilograms == 77)
    }

    @Test func pendingManualDraftIsNeverSavedOrDiscardedByImport() throws {
        let repo = repository()
        repo.context.insert(Meal(rawText: "Pending"))
        #expect(throws: NellCheckedWriteError.self) {
            try repo.applyHealthImports([HealthKitDailyImport(date: day, stepCount: 1, calendar: calendar)])
        }
        #expect(repo.context.hasChanges)
        #expect(try ModelContext(repo.context.container).fetchCount(FetchDescriptor<Meal>()) == 0)
    }

    @Test func failedRemovalRestoresImportsAndCancelsPendingRefresh() async throws {
        let repo = repository()
        try repo.applyHealthImports([HealthKitDailyImport(date: day, stepCount: 10, weightKilograms: 73, calendar: calendar)])
        let row = try #require(repo.dailyRollup(on: day).stored)
        let failing = HealthDataRepository(context: repo.context, calendar: calendar) { _ in throw Failure.synthetic }
        let queries = SyntheticHealthQueries()
        queries.data = completeData()
        let pause = PausedHealthRead()
        queries.onRead = { metric in if metric == .steps { await pause.pause() } }
        let sync = HealthSync(queries: queries)
        let task = sync.start(repository: repo, asOf: noon)
        await pause.waitForPause()
        sync.removeImports(repository: failing)
        pause.resume()
        await task.value
        #expect(sync.state == .removalFailed && !repo.context.hasChanges)
        #expect(row.healthStepCount == 10 && row.healthSleepHours == nil)
        #expect(repo.latestBodyMetric()?.weightKilograms == 73)
    }

    @Test func generationChangeDuringPermissionRequestPreventsQueries() async {
        let queries = SyntheticHealthQueries()
        let pause = PausedHealthRead()
        queries.onRequest = { await pause.pause() }
        let sync = HealthSync(queries: queries, generation: { queries.generation })
        let task = sync.start(repository: repository(), asOf: noon)
        await pause.waitForPause()
        queries.generation = UUID()
        pause.resume()
        await task.value
        #expect(queries.reads.isEmpty && sync.state == .idle)
    }

    @Test func resetDuringLastQueryCannotRepopulateStore() async throws {
        let repo = repository()
        let queries = SyntheticHealthQueries()
        queries.data = completeData()
        let pause = PausedHealthRead()
        queries.onRead = { metric in if metric == .height { await pause.pause() } }
        let sync = HealthSync(queries: queries, generation: { queries.generation })
        try repo.addMealChecked(Meal(timestamp: noon, rawText: "Before reset"))
        let task = sync.start(repository: repo, asOf: noon)
        await pause.waitForPause()
        let count = try NellDataReset.recordCount(context: repo.context)
        try NellDataReset.eraseRecords(context: repo.context, expectedCount: count)
        queries.generation = UUID()
        pause.resume()
        await task.value
        #expect(try NellDataReset.recordCount(context: repo.context) == 0)
        #expect(sync.state == .idle)
    }

    @Test func lateCallbackCannotOverwriteNewerSyncOrItsStatus() async throws {
        let repo = repository()
        let queries = SyntheticHealthQueries()
        queries.data = completeData()
        let pause = PausedHealthRead()
        queries.onRead = { metric in if metric == .height { await pause.pause() } }
        let sync = HealthSync(queries: queries)
        let old = sync.start(repository: repo, asOf: noon)
        await pause.waitForPause()
        queries.onRead = nil
        queries.data = [.steps: .quantities([day: 9999])]
        await sync.start(repository: repo, asOf: noon.addingTimeInterval(1)).value
        let newer = try receipt(sync)
        pause.resume()
        await old.value
        #expect(sync.state == .finished(newer))
        let row = try #require(repo.dailyRollup(on: day).stored)
        #expect(row.healthStepCount == 9999 && row.healthWorkoutCount == nil)
        #expect(repo.recentBodyMetrics().isEmpty)
    }
}
