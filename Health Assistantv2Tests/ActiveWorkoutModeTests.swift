import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct ActiveWorkoutModeTests {
    private func makeContext() -> ModelContext {
        ModelContext(PersistenceController(inMemory: true).container)
    }

    private func makePlan(repo: HealthDataRepository) throws -> WorkoutPlan {
        let plan = WorkoutPlan(
            title: "Home strength",
            goalText: "Controlled strength",
            estimatedDurationMinutes: 30,
            targetEffort: 6,
            locationNameSnapshot: "Home"
        )
        try repo.addWorkoutPlan(plan)
        try repo.addWorkoutStep(
            WorkoutStep(
                order: 0,
                type: .exercise,
                title: "Goblet squat",
                sets: 2,
                reps: 8,
                targetWeightKilograms: 12,
                restSeconds: 60,
                equipmentNameSnapshot: "Dumbbells"
            ),
            to: plan
        )
        try repo.addWorkoutStep(
            WorkoutStep(
                order: 1,
                type: .cooldown,
                title: "Easy mobility",
                durationSeconds: 180
            ),
            to: plan
        )
        return plan
    }

    @Test func startCreatesDurableOrderedSnapshot() throws {
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let plan = try makePlan(repo: repo)

        let session = try #require(try repo.startActiveWorkout(from: plan))

        #expect(session.sourcePlanIDSnapshot == plan.id)
        #expect(session.titleSnapshot == "Home strength")
        #expect(session.locationNameSnapshot == "Home")
        #expect(session.status == .inProgress)
        #expect(session.orderedSteps.map(\.title) == ["Goblet squat", "Easy mobility"])
        #expect(session.currentStep?.status == .active)
        #expect(session.orderedSteps[0].plannedSets == 2)
        #expect(session.orderedSteps[0].plannedWeightKilograms == 12)
    }

    @Test func completingSetsStartsRestAndAdvancesAfterFinalSet() throws {
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let session = try #require(try repo.startActiveWorkout(from: makePlan(repo: repo)))
        let squat = try #require(session.currentStep)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let firstFinishedStep = try repo.completeActiveWorkoutSet(
            squat,
            reps: 8,
            weightKilograms: 14,
            at: now
        )

        #expect(!firstFinishedStep)
        #expect(squat.completedSets == 1)
        #expect(squat.status == .active)
        #expect(session.restDurationSeconds == 60)
        #expect(session.remainingRestSeconds(at: now) == 60)

        try repo.clearRestTimer(for: session)
        let secondFinishedStep = try repo.completeActiveWorkoutSet(
            squat,
            reps: 7,
            weightKilograms: 14,
            at: now.addingTimeInterval(90)
        )

        #expect(secondFinishedStep)
        #expect(squat.status == .completed)
        #expect(squat.completedSets == 2)
        #expect(squat.actualReps == 7)
        #expect(squat.actualWeightKilograms == 14)
        #expect(session.currentStep?.title == "Easy mobility")
        #expect(session.currentStep?.status == .active)
    }

    @Test func dateBasedTimersRecoverAndPauseDeterministically() throws {
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let session = try #require(try repo.startActiveWorkout(from: makePlan(repo: repo)))
        let timedStep = session.orderedSteps[1]
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        try repo.moveToNextActiveWorkoutStep(session, at: start)
        try repo.startActiveStepTimer(timedStep, at: start)
        #expect(timedStep.timerElapsedSeconds(at: start.addingTimeInterval(45)) == 45)
        #expect(timedStep.timerRemainingSeconds(at: start.addingTimeInterval(45)) == 135)

        try repo.pauseActiveStepTimer(timedStep, at: start.addingTimeInterval(45))
        #expect(!timedStep.timerIsRunning)
        #expect(timedStep.timerAccumulatedSeconds == 45)
        #expect(timedStep.actualDurationSeconds == 45)
    }

    @Test func pauseAndResumePreserveElapsedWorkoutTime() throws {
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let session = try #require(try repo.startActiveWorkout(from: makePlan(repo: repo), at: start))

        try repo.pauseActiveWorkout(session, at: start.addingTimeInterval(90))
        #expect(session.status == .paused)
        #expect(session.accumulatedActiveSeconds == 90)
        #expect(session.elapsedSeconds(at: start.addingTimeInterval(300)) == 90)

        try repo.resumeActiveWorkout(session, at: start.addingTimeInterval(120))
        #expect(session.status == .inProgress)
        #expect(session.elapsedSeconds(at: start.addingTimeInterval(150)) == 120)
    }

    @Test func finishingWritesExactlyOneExistingWorkoutLog() throws {
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let session = try #require(try repo.startActiveWorkout(from: makePlan(repo: repo)))
        let squat = try #require(session.currentStep)

        _ = try repo.completeActiveWorkoutSet(squat, reps: 8, weightKilograms: 12)
        _ = try repo.completeActiveWorkoutSet(squat, reps: 6, weightKilograms: 14)
        if let cooldown = session.currentStep {
            try repo.completeActiveWorkoutStep(cooldown)
        }

        let saved = try repo.finishActiveWorkout(session, actualEffort: 7, notes: "Felt controlled")
        let repeated = try repo.finishActiveWorkout(session, actualEffort: 7, notes: "Duplicate attempt")
        #expect(saved == .saved)
        #expect(repeated == .alreadySaved)
        #expect(session.notes == "Felt controlled")
        #expect(repo.recentEvents().filter { $0.type == .workoutCompleted }.count == 1)

        #expect(session.status == .completed)
        #expect(session.workoutLogCreated)
        #expect(session.actualEffort == 7)
        #expect(repo.allWorkouts().count == 1)
        #expect(repo.allWorkouts().first?.type == "Home strength")
        let sets = try #require(repo.allWorkouts().first).sets.sorted { $0.order < $1.order }
        #expect(sets.count == 2)
        #expect(sets.map(\.reps) == [8, 6])
        #expect(sets.map(\.weightKilograms) == [12, 14])
        #expect(sets.allSatisfy { $0.individuallyRecorded == true })
    }

    @Test func endingEarlyDoesNotCreateCompletedWorkoutLog() throws {
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let session = try #require(try repo.startActiveWorkout(from: makePlan(repo: repo)))

        try repo.abandonActiveWorkout(session)

        #expect(session.status == .abandoned)
        #expect(repo.allWorkouts().isEmpty)
    }

    @Test func restAdjustmentsAndPausedCountdownAreDurable() throws {
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let session = try #require(try repo.startActiveWorkout(from: makePlan(repo: repo)))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try repo.startRestTimer(for: session, seconds: 60, at: start)
        try repo.adjustRestTimer(for: session, by: 15, at: start.addingTimeInterval(20))
        #expect(session.remainingRestSeconds(at: start.addingTimeInterval(20)) == 55)
        try repo.pauseActiveWorkout(session, at: start.addingTimeInterval(25))
        #expect(session.remainingRestSeconds(at: start.addingTimeInterval(300)) == 50)
        try repo.resumeActiveWorkout(session, at: start.addingTimeInterval(300))
        #expect(session.remainingRestSeconds(at: start.addingTimeInterval(310)) == 40)
        try repo.adjustRestTimer(for: session, by: -15, at: start.addingTimeInterval(310))
        #expect(session.remainingRestSeconds(at: start.addingTimeInterval(310)) == 25)
    }

    private func timedPlan(_ repo: HealthDataRepository) throws -> WorkoutPlan {
        let plan = WorkoutPlan(title: "Timed pair")
        try repo.addWorkoutPlan(plan)
        for index in 0..<2 {
            try repo.addWorkoutStep(WorkoutStep(order: index, type: .hold, title: "Hold \(index)", durationSeconds: 30), to: plan)
        }
        return plan
    }

    @Test func navigationPausesClocksAndPausedActionsCannotAdvance() throws {
        let repo = HealthDataRepository(context: makeContext())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let session = try #require(try repo.startActiveWorkout(from: timedPlan(repo), at: now))
        let first = session.orderedSteps[0]
        let last = session.orderedSteps[1]
        try repo.startActiveStepTimer(first, at: now)
        try repo.startActiveStepTimer(last, at: now)
        #expect(first.timerIsRunning && !last.timerIsRunning)
        try repo.moveToNextActiveWorkoutStep(session, at: now.addingTimeInterval(10))
        #expect(!first.timerIsRunning && first.timerAccumulatedSeconds == 10)
        try repo.startActiveStepTimer(last, at: now.addingTimeInterval(10))
        try repo.moveToPreviousActiveWorkoutStep(session, at: now.addingTimeInterval(20))
        #expect(!last.timerIsRunning && last.timerAccumulatedSeconds == 10)
        try repo.startActiveStepTimer(first, at: now.addingTimeInterval(20))
        try repo.pauseActiveWorkout(session, at: now.addingTimeInterval(25))
        try repo.moveToNextActiveWorkoutStep(session)
        try repo.moveActiveWorkout(session, to: 1)
        try repo.skipActiveWorkoutStep(first)
        try repo.completeActiveWorkoutStep(first)
        try repo.startActiveStepTimer(first)
        try repo.resetActiveStepTimer(first)
        try repo.startRestTimer(for: session, seconds: 60)
        #expect(session.currentStep?.id == first.id && first.status == .active)
        #expect(session.restStartedAt == nil && !first.timerIsRunning)
        #expect(first.timerAccumulatedSeconds == 15)
        try repo.resumeActiveWorkout(session, at: now.addingTimeInterval(125))
        #expect(!first.timerIsRunning)
        try repo.startActiveStepTimer(first, at: now.addingTimeInterval(125))
        try repo.abandonActiveWorkout(session, at: now.addingTimeInterval(130))
        #expect(first.timerAccumulatedSeconds == 20)
        #expect(session.elapsedSeconds() == 30)
        #expect(session.steps.allSatisfy { !$0.timerIsRunning && $0.timerStartedAt == nil })
        #expect(repo.allWorkouts().isEmpty)
    }

    @Test func unresolvedStepsWrapAndReopenPreservesRecordedSets() throws {
        let repo = HealthDataRepository(context: makeContext())
        let session = try #require(try repo.startActiveWorkout(from: makePlan(repo: repo)))
        let first = session.orderedSteps[0]
        let last = session.orderedSteps[1]
        try repo.completeActiveWorkoutSet(first, reps: 6, weightKilograms: 10)
        try repo.moveActiveWorkout(session, to: 1)
        #expect(session.unresolvedSteps.map(\.id) == [first.id, last.id])
        try repo.completeActiveWorkoutStep(last)
        #expect(!session.isPlanResolved && session.currentStep?.id == first.id)
        #expect(session.unresolvedSteps.map(\.id) == [first.id])
        try repo.skipActiveWorkoutStep(first)
        #expect(session.currentStep == nil && session.isPlanResolved)
        try repo.moveToPreviousActiveWorkoutStep(session)
        #expect(last.status == .completed)
        try repo.reopenActiveWorkoutStep(last)
        #expect(last.completedAt == nil && !session.isPlanResolved)
        try repo.startActiveStepTimer(last)
        try repo.reopenActiveWorkoutStep(first)
        #expect(!last.timerIsRunning && last.status == .pending)
        #expect(first.skippedAt == nil && session.currentStep?.id == first.id)
        #expect(first.completedSets == 1 && first.recordedSets.first?.reps == 6)
        try repo.moveToNextActiveWorkoutStep(session)
        try repo.skipActiveWorkoutStep(last)
        #expect(session.currentStep?.id == first.id && !session.isPlanResolved)
        try repo.pauseActiveWorkout(session)
        try repo.reopenActiveWorkoutStep(last)
        #expect(last.status == .skipped && session.currentStep?.id == first.id)
    }

    @Test func legacyCursorAndMultipleTimersAreReconciled() throws {
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let session = try #require(try repo.startActiveWorkout(from: timedPlan(repo), at: now))
        session.currentStepIndex = session.steps.count
        for step in session.steps {
            step.timerStartedAt = now
            step.timerIsRunning = true
        }
        session.orderedSteps[1].updatedAt = now.addingTimeInterval(4)
        try context.save()
        #expect(session.currentStep?.order == 0 && !session.isPlanResolved)
        try repo.recoverActiveWorkout(session, at: now.addingTimeInterval(15))
        #expect(session.currentStepIndex == 0 && session.currentStep?.timerIsRunning == true)
        #expect(session.steps.filter(\.timerIsRunning).count == 1)
        #expect(session.orderedSteps[1].timerAccumulatedSeconds == 4)
        try repo.pauseActiveWorkout(session, at: now.addingTimeInterval(20))
        #expect(session.steps.allSatisfy { !$0.timerIsRunning })
        try repo.resumeActiveWorkout(session, at: now.addingTimeInterval(90))
        try repo.startActiveStepTimer(session.orderedSteps[0], at: now.addingTimeInterval(90))
        try repo.finishActiveWorkout(session, actualEffort: nil, notes: nil, at: now.addingTimeInterval(100))
        #expect(session.steps.allSatisfy { !$0.timerIsRunning })
        #expect(session.orderedSteps[0].timerAccumulatedSeconds == 30)
        #expect(session.elapsedSeconds() == 30)
    }

    @Test func startingAndResumingOtherExecutionsPausesPreviousClocks() throws {
        let repo = HealthDataRepository(context: makeContext())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let plan = try timedPlan(repo)
        let first = try #require(try repo.startActiveWorkout(from: plan, at: now))
        try repo.startActiveStepTimer(first.orderedSteps[0], at: now)
        let second = try #require(try repo.startActiveWorkout(from: timedPlan(repo), at: now.addingTimeInterval(12)))
        #expect(first.status == .paused && first.orderedSteps[0].timerAccumulatedSeconds == 12)
        #expect(!first.orderedSteps[0].timerIsRunning)
        try repo.startActiveStepTimer(second.orderedSteps[0], at: now.addingTimeInterval(12))
        let reused = try repo.launchActiveWorkout(from: plan)
        #expect(reused?.id == first.id && repo.resumableActiveWorkouts().count == 2)
        try repo.resumeActiveWorkout(first, at: now.addingTimeInterval(60))
        #expect(second.status == .paused && !second.orderedSteps[0].timerIsRunning)
        #expect(first.elapsedSeconds(at: now.addingTimeInterval(70)) == 22)
    }

    @Test func wallClockChangesClampTimersAndExpiredRestStaysExpired() throws {
        let repo = HealthDataRepository(context: makeContext())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let earlier = now.addingTimeInterval(-3600)
        let later = now.addingTimeInterval(18_000)
        let session = try #require(try repo.startActiveWorkout(from: timedPlan(repo), at: now))
        let first = try #require(session.currentStep)
        try repo.startActiveStepTimer(first, at: now)
        #expect(first.timerElapsedSeconds(at: earlier) == 0 && session.elapsedSeconds(at: earlier) == 0)
        try repo.recoverActiveWorkout(session, at: earlier)
        #expect(first.timerElapsedSeconds(at: earlier.addingTimeInterval(5)) == 5)
        #expect(session.elapsedSeconds(at: earlier.addingTimeInterval(5)) == 5)
        try repo.startRestTimer(for: session, seconds: 60, at: now)
        #expect(!first.timerIsRunning && session.remainingRestSeconds(at: earlier) == 60)
        try repo.recoverActiveWorkout(session, at: earlier)
        #expect(session.remainingRestSeconds(at: earlier.addingTimeInterval(5)) == 55)
        #expect(session.remainingRestSeconds(at: later) == 0)
        try repo.pauseActiveWorkout(session, at: later)
        #expect(session.remainingRestSeconds(at: earlier) == 0)
        try repo.resumeActiveWorkout(session, at: later.addingTimeInterval(60))
        #expect(session.remainingRestSeconds(at: later.addingTimeInterval(61)) == 0)
        try repo.adjustRestTimer(for: session, by: 15, at: later.addingTimeInterval(61))
        #expect(session.remainingRestSeconds(at: later.addingTimeInterval(61)) == 15)
    }

    @Test func exerciseRestPauseAndFinishSurviveDiskReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Interrupted.store")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hoursLater = now.addingTimeInterval(10_800)
        do {
            let store = try PersistenceController(storeURL: url)
            let repo = HealthDataRepository(context: store.container.mainContext)
            let session = try #require(try repo.startActiveWorkout(from: timedPlan(repo), at: now))
            try repo.moveToNextActiveWorkoutStep(session, at: now)
            try repo.startActiveStepTimer(session.orderedSteps[1], at: now)
        }
        do {
            let store = try PersistenceController(storeURL: url)
            let repo = HealthDataRepository(context: store.container.mainContext)
            let session = try #require(repo.resumableActiveWorkouts().first)
            try repo.recoverActiveWorkout(session, at: hoursLater)
            #expect(session.currentStepIndex == 1 && session.currentStep?.timerIsRunning == true)
            #expect(session.currentStep?.timerElapsedSeconds(at: hoursLater) == 10_800)
            #expect(session.currentStep?.timerRemainingSeconds(at: hoursLater) == 0)
            #expect(!repo.context.hasChanges)
            try repo.startRestTimer(for: session, seconds: 90, at: hoursLater)
        }
        do {
            let store = try PersistenceController(storeURL: url)
            let repo = HealthDataRepository(context: store.container.mainContext)
            let session = try #require(repo.resumableActiveWorkouts().first)
            #expect(session.currentStep?.timerAccumulatedSeconds == 10_800)
            #expect(session.remainingRestSeconds(at: hoursLater.addingTimeInterval(25)) == 65)
            #expect(session.remainingRestSeconds(at: hoursLater.addingTimeInterval(7200)) == 0)
            try repo.pauseActiveWorkout(session, at: hoursLater.addingTimeInterval(25))
        }
        do {
            let store = try PersistenceController(storeURL: url)
            let repo = HealthDataRepository(context: store.container.mainContext)
            let session = try #require(repo.resumableActiveWorkouts().first)
            let resume = hoursLater.addingTimeInterval(7200)
            #expect(session.remainingRestSeconds(at: resume) == 65)
            try repo.resumeActiveWorkout(session, at: resume)
            #expect(session.remainingRestSeconds(at: resume.addingTimeInterval(5)) == 60)
            enum Failure: Error { case injected }
            let failing = HealthDataRepository(context: repo.context) { _ in throw Failure.injected }
            #expect(throws: Failure.self) {
                try failing.finishActiveWorkout(session, actualEffort: 4, notes: "Saved", at: resume.addingTimeInterval(5))
            }
        }
        do {
            let store = try PersistenceController(storeURL: url)
            let repo = HealthDataRepository(context: store.container.mainContext)
            let session = try #require(repo.resumableActiveWorkouts().first)
            let finish = hoursLater.addingTimeInterval(7205)
            #expect(session.remainingRestSeconds(at: finish) == 60)
            #expect(try repo.context.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
            #expect(try repo.context.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
            #expect(try repo.context.fetchCount(FetchDescriptor<DailyRollup>()) == 0)
            try repo.finishActiveWorkout(session, actualEffort: 4, notes: "Saved", at: finish)
        }
        do {
            let store = try PersistenceController(storeURL: url)
            let repo = HealthDataRepository(context: store.container.mainContext)
            let session = try #require(repo.recentFinishedWorkouts().first)
            #expect(session.hasSavedWorkout && session.elapsedSeconds() == 10_830)
            #expect(session.restEndsAt == nil && session.notes == "Saved")
            let outcome = try repo.finishActiveWorkout(session, actualEffort: 7, notes: nil)
            #expect(outcome == .alreadySaved)
            #expect(repo.allWorkouts().count == 1 && repo.recentEvents().count == 1)
            let completedAt = hoursLater.addingTimeInterval(7205)
            let saved = repo.recentRollups(days: 1, endingOn: completedAt)
            #expect(saved.count == 1 && saved.first?.workoutCompleted == true)
            #expect(saved.first?.date == Calendar.current.startOfDay(for: completedAt))
        }
    }

    @Test func recoveryRunsSaveHookEvenWhenNoClockNeedsRepair() throws {
        enum Failure: Error { case injected }
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let now = Date.now
        let session = try #require(try repo.startActiveWorkout(from: makePlan(repo: repo), at: now))
        let failing = HealthDataRepository(context: context) { _ in throw Failure.injected }
        #expect(throws: Failure.self) { try failing.recoverActiveWorkout(session, at: now) }
        #expect(!context.hasChanges && session.activeSegmentStartedAt == now)
        try repo.recoverActiveWorkout(session, at: now)
    }

    @Test func failedStartAndResumeRestoreRunningTimerInOtherSession() throws {
        enum Failure: Error { case injected }
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let plan = try makePlan(repo: repo)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let later = start.addingTimeInterval(30)
        let first = try #require(try repo.startActiveWorkout(from: plan, at: start))
        try repo.moveToNextActiveWorkoutStep(first, at: start)
        let timer = try #require(first.currentStep)
        try repo.startActiveStepTimer(timer, at: start)
        let failing = HealthDataRepository(context: context) { staged in
            #expect(!staged.autosaveEnabled)
            #expect(first.status == .paused && !timer.timerIsRunning)
            throw Failure.injected
        }
        #expect(throws: Failure.self) { try failing.startActiveWorkout(from: plan, at: later) }
        #expect(first.status == .inProgress && first.activeSegmentStartedAt == start)
        #expect(timer.timerIsRunning && timer.timerStartedAt == start && timer.actualDurationSeconds == nil)
        #expect(!context.hasChanges && repo.activeWorkoutSessions().count == 1)

        let second = try #require(try repo.startActiveWorkout(from: plan, at: later))
        try repo.resumeActiveWorkout(first, at: later)
        try repo.startActiveStepTimer(timer, at: later)
        let resume = later.addingTimeInterval(12)
        #expect(throws: Failure.self) { try failing.resumeActiveWorkout(second, at: resume) }
        #expect(second.status == .paused && second.activeSegmentStartedAt == nil)
        #expect(first.status == .inProgress && first.updatedAt == later && first.accumulatedActiveSeconds == 30)
        #expect(timer.timerStartedAt == later && timer.timerIsRunning && timer.timerAccumulatedSeconds == 30)
        #expect(!context.hasChanges)
        try repo.resumeActiveWorkout(second, at: resume)
        #expect(second.status == .inProgress && first.status == .paused)
        #expect(timer.timerAccumulatedSeconds == 42 && !timer.timerIsRunning)
        #expect(try ModelContext(context.container).fetchCount(FetchDescriptor<ActiveWorkoutSession>()) == 2)
    }

    @Test func transitionSaveFailuresThrowAndRestoreLiveAndStoredState() throws {
        enum Failure: Error { case injected }
        let context = makeContext()
        let repo = HealthDataRepository(context: context)
        let failing = HealthDataRepository(context: context) { _ in throw Failure.injected }
        let plan = try makePlan(repo: repo)
        #expect(throws: Failure.self) { try failing.launchActiveWorkout(from: plan) }
        #expect(try ModelContext(context.container).fetchCount(FetchDescriptor<ActiveWorkoutSession>()) == 0)
        #expect(try ModelContext(context.container).fetchCount(FetchDescriptor<ActiveWorkoutStep>()) == 0)
        let session = try #require(try repo.launchActiveWorkout(from: plan))
        let first = try #require(session.currentStep)
        #expect(throws: Failure.self) { try failing.pauseActiveWorkout(session) }
        #expect(throws: Failure.self) { try failing.startRestTimer(for: session, seconds: 15) }
        #expect(throws: Failure.self) { try failing.moveToNextActiveWorkoutStep(session) }
        #expect(throws: Failure.self) { try failing.updateActiveWorkoutStep(first) { first.actualReps = 3 } }
        #expect(throws: Failure.self) { try failing.completeActiveWorkoutSet(first, reps: 7, weightKilograms: 11) }
        #expect(throws: Failure.self) { try failing.skipActiveWorkoutStep(first) }
        #expect(throws: Failure.self) { try failing.abandonActiveWorkout(session) }
        #expect(session.status == .inProgress && session.currentStep?.id == first.id)
        #expect(first.actualReps == nil && first.recordedSets.isEmpty && first.completedSets == 0)
        #expect(session.restStartedAt == nil && !context.hasChanges)
        let fresh = ModelContext(context.container)
        let saved = try #require(try fresh.fetch(FetchDescriptor<ActiveWorkoutSession>()).first)
        #expect(saved.status == .inProgress && saved.currentStepIndex == 0)
        #expect(saved.currentStep?.completedSets == 0 && saved.restEndsAt == nil)
        try repo.moveToNextActiveWorkoutStep(session)
        let last = try #require(session.currentStep)
        #expect(throws: Failure.self) { try failing.startActiveStepTimer(last) }
        #expect(!last.timerIsRunning)
        try repo.pauseActiveWorkout(session)
        #expect(throws: Failure.self) { try failing.resumeActiveWorkout(session) }
        #expect(session.status == .paused && !context.hasChanges)
    }
}
