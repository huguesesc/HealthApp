import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellActiveWorkoutBoundaryTests {
    @Test func resolvingLastStepDoesNotCompleteOrLogWorkoutBeforeConfirmation() throws {
        let controller = PersistenceController(inMemory: true)
        let repository = HealthDataRepository(context: controller.container.mainContext)

        let plan = WorkoutPlan(title: "Boundary test")
        try repository.addWorkoutPlan(plan)
        try repository.addWorkoutStep(
            WorkoutStep(
                order: 0,
                type: .mobility,
                title: "Side stretch",
                durationSeconds: 30
            ),
            to: plan
        )

        let session = try #require(try repository.startActiveWorkout(from: plan))
        let step = try #require(session.currentStep)

        try repository.completeActiveWorkoutStep(step)

        #expect(session.isPlanResolved)
        #expect(session.progressFraction == 1)
        #expect(session.currentStep == nil)
        #expect(session.status == .inProgress)
        #expect(!session.workoutLogCreated)
        #expect(repository.allWorkouts().isEmpty)

        // Drafting and cancelling the sheet must not touch the execution.
        var cancelled = ActiveWorkoutFinishDraft(session: session)
        cancelled.notes = "Discard this"
        cancelled.effort = 9
        let fresh = ModelContext(controller.container)
        let stored = try #require(try fresh.fetch(FetchDescriptor<ActiveWorkoutSession>()).first)
        #expect(stored.isPlanResolved && stored.isResumable)
        #expect(stored.notes == nil && stored.actualEffort == nil)
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)

        try repository.finishActiveWorkout(session, actualEffort: 5, notes: nil)

        #expect(session.status == .completed)
        #expect(session.workoutLogCreated)
        #expect(repository.allWorkouts().count == 1)
    }

    private enum SaveFailure: Error { case injected }

    private func start(_ repo: HealthDataRepository, at date: Date) throws -> ActiveWorkoutSession {
        let plan = WorkoutPlan(title: "Strength")
        try repo.addWorkoutPlan(plan)
        try repo.addWorkoutStep(WorkoutStep(order: 0, type: .exercise, title: "Row", sets: 3, reps: 8), to: plan)
        try repo.addWorkoutStep(WorkoutStep(order: 1, type: .hold, title: "Hold", durationSeconds: 30), to: plan)
        return try #require(try repo.startActiveWorkout(from: plan, at: date))
    }

    @Test func failedFinishRestoresExecutionAndDraftThenRetriesOnce() throws {
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let repo = HealthDataRepository(context: context)
        let now = Date.now
        let session = try start(repo, at: now)
        let first = try #require(session.currentStep)
        try repo.completeActiveWorkoutSet(first, reps: 7, weightKilograms: 11)
        try repo.skipActiveWorkoutStep(first)
        let hold = try #require(session.currentStep)
        try repo.startActiveStepTimer(hold, at: now)
        var draft = ActiveWorkoutFinishDraft(session: session)
        draft.effort = 8
        draft.notes = "  Keep these notes  "
        var attempts = 0
        let checked = HealthDataRepository(context: context) { staged in
            attempts += 1
            #expect(session.hasSavedWorkout)
            #expect(!hold.timerIsRunning)
            #expect(staged.insertedModelsArray.contains { $0 is WorkoutSession })
            #expect(staged.insertedModelsArray.contains { $0 is ActivityEvent })
            #expect(staged.insertedModelsArray.contains { $0 is DailyRollup })
            if attempts == 1 { throw SaveFailure.injected }
        }
        #expect(throws: SaveFailure.self) { try draft.save(session, using: checked) }
        #expect(attempts == 1)
        #expect(!context.hasChanges)
        #expect(session.status == .inProgress && !session.workoutLogCreated)
        #expect(session.notes == nil && session.actualEffort == nil)
        #expect(session.completedAt == nil && session.activeSegmentStartedAt == now)
        #expect(hold.timerIsRunning && hold.timerStartedAt == now)
        #expect(draft.effort == 8 && draft.notes == "  Keep these notes  ")
        #expect(NellWorkoutActivityProjection.make(session: session, revealNames: false) != nil)

        let afterFailure = ModelContext(container)
        let unfinished = try #require(try afterFailure.fetch(FetchDescriptor<ActiveWorkoutSession>()).first)
        #expect(unfinished.status == .inProgress && !unfinished.workoutLogCreated)
        #expect(unfinished.currentStep?.timerIsRunning == true)
        #expect(try afterFailure.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
        #expect(try afterFailure.fetchCount(FetchDescriptor<ExerciseSet>()) == 0)
        #expect(try afterFailure.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
        #expect(try afterFailure.fetchCount(FetchDescriptor<DailyRollup>()) == 0)

        let result = try draft.save(session, using: checked)
        #expect(result == .saved)
        #expect(attempts == 2)
        #expect(NellWorkoutActivityProjection.make(session: session, revealNames: false) == nil)
        let staleRepo = HealthDataRepository(context: afterFailure)
        let duplicate = try staleRepo.finishActiveWorkout(unfinished, actualEffort: 1, notes: "Stale")
        #expect(duplicate == .alreadySaved)

        let fresh = ModelContext(container)
        let completed = try #require(try fresh.fetch(FetchDescriptor<ActiveWorkoutSession>()).first)
        #expect(completed.hasSavedWorkout && !completed.isPlanResolved)
        #expect(completed.executionLabel == "Partial workout saved")
        #expect(completed.notes == "Keep these notes" && completed.actualEffort == 8)
        #expect(completed.currentStep?.timerIsRunning == false)
        #expect(completed.unresolvedSteps.map(\.title) == ["Hold"])
        let reopened = try HealthDataRepository(context: fresh).finishActiveWorkout(completed, actualEffort: 1, notes: nil)
        #expect(reopened == .alreadySaved)
        let logs = try fresh.fetch(FetchDescriptor<WorkoutSession>())
        let events = try fresh.fetch(FetchDescriptor<ActivityEvent>())
        let rollups = try fresh.fetch(FetchDescriptor<DailyRollup>())
        #expect(logs.count == 1 && events.count == 1 && rollups.count == 1)
        #expect(events.first?.type == .workoutCompleted && events.first?.timestamp == completed.completedAt)
        #expect(rollups.first?.workoutCompleted == true && rollups.first?.workoutType == "Strength")
        let log = try #require(logs.first)
        #expect(log.perceivedEffort == 8 && log.sets.count == 1)
        #expect(log.sets.first?.individuallyRecorded == true)
        #expect(log.sets.first?.reps == 7 && log.sets.first?.weightKilograms == 11)
    }

    @Test func pausedFinishUpdatesOnlyCompletionDayAndRestoresExistingRollupOnFailure() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let session = try start(repo, at: date)
        try repo.completeActiveWorkoutStep(try #require(session.currentStep), at: date)
        try repo.startRestTimer(for: session, seconds: 45, at: date)
        try repo.pauseActiveWorkout(session, at: date)
        let rollup = DailyRollup(date: Calendar.current.startOfDay(for: date), mealsLogged: 2,
                                 healthStepCount: 123, summaryText: "Earlier summary")
        context.insert(rollup)
        try context.save()
        let failing = HealthDataRepository(context: context) { _ in throw SaveFailure.injected }
        #expect(throws: SaveFailure.self) {
            try failing.finishActiveWorkout(session, actualEffort: 8, notes: nil, at: date)
        }
        #expect(!rollup.workoutCompleted && rollup.summaryText == "Earlier summary")
        #expect(session.status == .paused && session.remainingRestSeconds(at: date) == 45)
        try repo.finishActiveWorkout(session, actualEffort: 8, notes: nil, at: date.addingTimeInterval(30))
        let fresh = ModelContext(context.container)
        let rollups = try fresh.fetch(FetchDescriptor<DailyRollup>())
        #expect(rollups.count == 1)
        #expect(rollups.first?.workoutCompleted == true && rollups.first?.summaryText == nil)
        #expect(rollups.first?.mealsLogged == 2 && rollups.first?.healthStepCount == 123)
        let saved = try #require(try fresh.fetch(FetchDescriptor<WorkoutSession>()).first)
        #expect(saved.durationMinutes == nil)
        #expect(saved.sets.count == 3 && saved.sets.allSatisfy { $0.individuallyRecorded == false })
        #expect(session.restStartedAt == nil && session.restDurationSeconds == nil)
    }

    @Test func unrelatedPendingChangesAreNeitherSavedNorRolledBack() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let session = try start(repo, at: .now)
        let plan = try #require(try context.fetch(FetchDescriptor<WorkoutPlan>()).first)
        plan.title = "Unrelated pending title"
        #expect(throws: NellCheckedWriteError.self) {
            try repo.finishActiveWorkout(session, actualEffort: 4, notes: nil)
        }
        #expect(context.hasChanges && plan.title == "Unrelated pending title")
        #expect(session.status == .inProgress && session.titleSnapshot == "Strength")
        let fresh = ModelContext(context.container)
        #expect(try fresh.fetch(FetchDescriptor<WorkoutPlan>()).first?.title == "Strength")
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
        try context.save()
        try repo.finishActiveWorkout(session, actualEffort: 4, notes: nil)
        #expect(repo.allWorkouts().first?.type == "Strength")
    }

    @Test func legacyCompletionAndAbandonmentNeverCreateHistory() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let legacy = ActiveWorkoutSession(status: .completed, titleSnapshot: "Legacy")
        context.insert(legacy)
        try context.save()
        let review = try repo.finishActiveWorkout(legacy, actualEffort: 5, notes: nil)
        #expect(review == .needsHistoryReview)
        #expect(!legacy.workoutLogCreated && legacy.actualEffort == nil)
        let session = try start(repo, at: .now)
        try repo.abandonActiveWorkout(session)
        let abandoned = try repo.finishActiveWorkout(session, actualEffort: 5, notes: nil)
        #expect(abandoned == .abandoned)
        let fresh = ModelContext(context.container)
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<DailyRollup>()) == 0)
    }
}
