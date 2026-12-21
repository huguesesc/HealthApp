import Foundation
import SwiftData

enum WorkoutCompletionOutcome: Equatable {
    case saved
    case alreadySaved
    case needsHistoryReview
    case abandoned
}

enum WorkoutWriteError: Error {
    case staleSession
    case invalidStep
}

private extension CheckedWriteRollback {
    // Navigation, timer recovery and resolution can change steps other than
    // the selected one. Keep the raw set history even if it cannot be decoded.
    func captureExecution(_ session: ActiveWorkoutSession) {
        capture(session, \.updatedAt)
        capture(session, \.completedAt, \.activeSegmentStartedAt, \.restStartedAt, \.restEndsAt)
        capture(session, \.statusRaw)
        capture(session, \.actualEffort, \.restDurationSeconds)
        capture(session, \.notes)
        capture(session, \.currentStepIndex, \.accumulatedActiveSeconds)
        capture(session, \.workoutLogCreated)
        for step in session.steps {
            capture(step, \.updatedAt)
            capture(step, \.startedAt, \.completedAt, \.skippedAt, \.timerStartedAt)
            capture(step, \.statusRaw)
            capture(step, \.completedSets, \.timerAccumulatedSeconds)
            capture(step, \.completedSetRecordsJSON, \.actualNotes)
            capture(step, \.actualReps, \.actualDurationSeconds)
            capture(step, \.actualDistanceMeters, \.actualWeightKilograms)
            capture(step, \.timerIsRunning)
        }
    }
}

@MainActor
extension HealthDataRepository {
    // MARK: - Session lifecycle

    func launchActiveWorkout(from plan: WorkoutPlan) throws -> ActiveWorkoutSession? {
        let sessions = try context.fetch(FetchDescriptor<ActiveWorkoutSession>())
        if let existing = ActiveWorkoutSession.resumeOrder(sessions).first(where: { $0.sourcePlanIDSnapshot == plan.id }) {
            return existing
        }
        return try startActiveWorkout(from: plan)
    }

    /// Creates a durable execution snapshot from a saved plan. Returns nil for an
    /// empty plan because there is nothing useful to execute.
    @discardableResult
    func startActiveWorkout(from plan: WorkoutPlan, at now: Date = .now) throws -> ActiveWorkoutSession? {
        let planSteps = plan.orderedSteps
        guard !planSteps.isEmpty else { return nil }

        return try checkedWrite { rollback in
            try pauseOtherExecutions(except: nil, at: now, rollback: rollback)
            return stageExecution(from: plan, planSteps: planSteps, at: now)
        }
    }

    private func stageExecution(from plan: WorkoutPlan, planSteps: [WorkoutStep], at now: Date) -> ActiveWorkoutSession {
        let session = ActiveWorkoutSession(
            createdAt: now,
            updatedAt: now,
            startedAt: now,
            sourcePlanIDSnapshot: plan.id,
            titleSnapshot: plan.title,
            goalSnapshot: plan.goalText,
            locationNameSnapshot: plan.locationNameSnapshot,
            targetEffortSnapshot: plan.targetEffort,
            activeSegmentStartedAt: now
        )
        context.insert(session)

        var executionSteps: [ActiveWorkoutStep] = []
        for (index, planStep) in planSteps.enumerated() {
            let step = ActiveWorkoutStep(
                createdAt: now, updatedAt: now,
                order: index,
                sourcePlanStepIDSnapshot: planStep.id,
                type: planStep.type,
                exerciseIDSnapshot: planStep.exerciseIDSnapshot,
                title: planStep.title,
                instruction: planStep.instruction,
                plannedSets: planStep.sets,
                plannedReps: planStep.reps,
                plannedDurationSeconds: planStep.durationSeconds,
                plannedDistanceMeters: planStep.distanceMeters,
                plannedWeightKilograms: planStep.targetWeightKilograms,
                plannedRestSeconds: planStep.restSeconds,
                side: planStep.side,
                equipmentNameSnapshot: planStep.equipmentNameSnapshot,
                plannedNotes: planStep.notes,
                status: index == 0 ? .active : .pending
            )
            context.insert(step)
            executionSteps.append(step)
        }
        session.steps = executionSteps

        return session
    }

    func activeWorkoutSessions() -> [ActiveWorkoutSession] {
        fetchActiveWorkoutModels(
            FetchDescriptor<ActiveWorkoutSession>(
                sortBy: [SortDescriptor(\ActiveWorkoutSession.updatedAt, order: .reverse)]
            )
        )
    }

    func resumableActiveWorkouts() -> [ActiveWorkoutSession] {
        ActiveWorkoutSession.resumeOrder(activeWorkoutSessions())
    }

    func recentFinishedWorkouts(limit: Int = 20) -> [ActiveWorkoutSession] {
        Array(
            activeWorkoutSessions()
                .filter { $0.status == .completed || $0.status == .abandoned }
                .prefix(max(limit, 0))
        )
    }

    func pauseActiveWorkout(_ session: ActiveWorkoutSession, at date: Date = .now) throws {
        guard session.status == .inProgress else { return }
        try change(session, at: date) { pause(session, at: date) }
    }

    private func pause(_ session: ActiveWorkoutSession, at date: Date) {
        stopClocks(session, at: date)
        if let remaining = session.remainingRestSeconds(at: date) {
            session.restDurationSeconds = remaining
            session.restEndsAt = nil
        }
        session.statusRaw = ActiveWorkoutStatus.paused.rawValue
        session.updatedAt = date
    }

    func resumeActiveWorkout(_ session: ActiveWorkoutSession, at date: Date = .now) throws {
        guard session.status == .paused else { return }
        try change(session, at: date, pausingOthers: true) {
            stopTimers(session, at: date)
            if let remaining = session.remainingRestSeconds(at: date) {
                session.restStartedAt = date
                session.restEndsAt = date.addingTimeInterval(Double(remaining))
            }
            session.statusRaw = ActiveWorkoutStatus.inProgress.rawValue
            session.activeSegmentStartedAt = date
        }
    }

    func abandonActiveWorkout(_ session: ActiveWorkoutSession, at date: Date = .now) throws {
        guard session.isResumable else { return }
        try change(session, at: date) {
            end(session, as: .abandoned, at: date)
        }
    }

    private func end(_ session: ActiveWorkoutSession, as status: ActiveWorkoutStatus, at date: Date) {
        stopClocks(session, at: date)
        clearRest(session)
        session.statusRaw = status.rawValue
        session.completedAt = date
        session.updatedAt = date
    }

    /// Check the persisted execution as well as the supplied instance. A second
    /// scene may still hold a registered pre-completion instance in its context.
    private func existingOutcome(for session: ActiveWorkoutSession) throws -> WorkoutCompletionOutcome? {
        guard session.modelContext === context else { throw WorkoutWriteError.staleSession }
        let reader = ModelContext(context.container)
        let sessionID = session.id
        let descriptor = FetchDescriptor<ActiveWorkoutSession>(
            predicate: #Predicate<ActiveWorkoutSession> { $0.id == sessionID }
        )
        guard let stored = try reader.fetch(descriptor).first else { throw WorkoutWriteError.staleSession }
        if stored.hasSavedWorkout { return .alreadySaved }
        if stored.status == .abandoned { return .abandoned }
        guard stored.isResumable, !stored.workoutLogCreated else { return .needsHistoryReview }
        guard stored.statusRaw == session.statusRaw, stored.updatedAt == session.updatedAt,
              !session.workoutLogCreated else { throw WorkoutWriteError.staleSession }
        return nil
    }

    private func requireCurrentExecution(_ session: ActiveWorkoutSession) throws {
        if try existingOutcome(for: session) != nil { throw WorkoutWriteError.staleSession }
    }

    @discardableResult
    func finishActiveWorkout(
        _ session: ActiveWorkoutSession,
        actualEffort: Int?,
        notes: String?,
        at date: Date = .now
    ) throws -> WorkoutCompletionOutcome {
        if let result = try existingOutcome(for: session) { return result }
        guard actualEffort.map({ (1...10).contains($0) }) ?? true else {
            throw NellDraftError("Choose an effort from 1 to 10 or leave it unrecorded.")
        }
        return try checkedWrite { rollback in
            rollback.captureExecution(session)
            end(session, as: .completed, at: date)
            session.actualEffort = actualEffort
            let trimmed = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
            session.notes = trimmed?.isEmpty == false ? trimmed : nil

            let workout = makeWorkoutLog(from: session, at: date)
            try stageWorkoutRollup(for: workout, rollback: rollback)
            context.insert(workout)
            context.insert(ActivityEvent(timestamp: date, type: .workoutCompleted, detail: workout.type))
            session.workoutLogCreated = true
            return .saved
        }
    }

    private func makeWorkoutLog(from session: ActiveWorkoutSession, at date: Date) -> WorkoutSession {
        let seconds = session.elapsedSeconds(at: date)
        return WorkoutSession(
            date: date, type: session.titleSnapshot,
            durationMinutes: seconds > 0 ? max(Int((Double(seconds) / 60).rounded()), 1) : nil,
            perceivedEffort: session.actualEffort, sets: executionSets(from: session)
        )
    }

    /// Update just the workout fields for the completion day. Preserve unrelated
    /// data, including Health imports, and invalidate any outdated daily narrative.
    func stageWorkoutRollup(for workout: WorkoutSession, rollback: CheckedWriteRollback) throws {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: workout.date)
        let latest = try context.fetch(FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\WorkoutSession.date, order: .reverse)]
        )).first { $0.date > workout.date && calendar.isDate($0.date, inSameDayAs: day) }
        let rollup = try stageRollup(on: day, rollback: rollback)
        rollup.workoutCompleted = true
        rollup.workoutType = latest?.type ?? workout.type
    }

    // MARK: - Navigation and step state

    private func change(_ session: ActiveWorkoutSession, at date: Date, pausingOthers: Bool = false,
                        _ stage: () throws -> Void) throws {
        try requireCurrentExecution(session)
        try checkedWrite { rollback in
            rollback.captureExecution(session)
            if pausingOthers { try pauseOtherExecutions(except: session, at: date, rollback: rollback) }
            try stage()
            session.updatedAt = date
        }
    }

    func moveActiveWorkout(_ session: ActiveWorkoutSession, to index: Int, at date: Date = .now) throws {
        guard session.status == .inProgress, session.orderedSteps.indices.contains(index) else { return }
        try change(session, at: date) { select(index, in: session, at: date) }
    }

    func moveToPreviousActiveWorkoutStep(_ session: ActiveWorkoutSession, at date: Date = .now) throws {
        try moveActiveWorkout(session, to: (session.selectedStepIndex ?? session.steps.count) - 1, at: date)
    }

    func moveToNextActiveWorkoutStep(_ session: ActiveWorkoutSession, at date: Date = .now) throws {
        guard let index = session.selectedStepIndex else { return }
        try moveActiveWorkout(session, to: index + 1, at: date)
    }

    func reopenActiveWorkoutStep(_ step: ActiveWorkoutStep, at date: Date = .now) throws {
        guard let session = step.session, session.status == .inProgress, step.isResolved,
              let index = session.orderedSteps.firstIndex(where: { $0.id == step.id }) else { return }
        try change(session, at: date) { select(index, in: session, reopen: true, at: date) }
    }

    /// The end sentinel is only valid once the entire plan is resolved.
    /// Navigating onto a resolved step previews it until explicitly reopened.
    private func select(_ index: Int, in session: ActiveWorkoutSession, reopen: Bool = false, at date: Date) {
        let steps = session.orderedSteps
        stopTimers(session, at: date)
        for (offset, step) in steps.enumerated() where offset != index && step.status == .active {
            step.statusRaw = ActiveWorkoutStepStatus.pending.rawValue
            step.updatedAt = date
        }
        session.currentStepIndex = index
        guard steps.indices.contains(index) else { return }
        let selected = steps[index]
        guard reopen || !selected.isResolved else { return }
        selected.statusRaw = ActiveWorkoutStepStatus.active.rawValue
        selected.completedAt = nil
        selected.skippedAt = nil
        selected.startedAt = selected.startedAt ?? date
        selected.updatedAt = date
    }

    func updateActiveWorkoutStep(_ step: ActiveWorkoutStep, _ edit: () -> Void) throws {
        guard let session = editableSession(for: step) else { throw WorkoutWriteError.invalidStep }
        let date = Date.now
        try change(session, at: date) {
            edit()
            step.updatedAt = date
        }
    }

    private func editableSession(for step: ActiveWorkoutStep) -> ActiveWorkoutSession? {
        guard let session = step.session, session.status == .inProgress,
              session.currentStep?.id == step.id, !step.isResolved else { return nil }
        return session
    }

    @discardableResult
    func completeActiveWorkoutSet(
        _ step: ActiveWorkoutStep,
        reps: Int?,
        weightKilograms: Double?,
        at date: Date = .now
    ) throws -> Bool {
        guard let session = editableSession(for: step), step.completedSets < step.plannedSetCount else { return false }
        guard reps.map({ (1...10_000).contains($0) }) ?? true,
              weightKilograms.map({ $0.isFinite && (0...2_000).contains($0) }) ?? true else {
            throw NellDraftError("Check reps and load before completing the set.")
        }
        let finished = step.completedSets + 1 == step.plannedSetCount
        try change(session, at: date) {
            stopTimers(session, at: date)
            clearRest(session)
            step.startedAt = step.startedAt ?? date
            step.statusRaw = ActiveWorkoutStepStatus.active.rawValue
            try step.recordConfirmedSet(reps: reps, weight: weightKilograms)
            step.completedSets += 1
            step.actualReps = reps
            step.actualWeightKilograms = weightKilograms
            step.updatedAt = date
            if finished { resolve(step, in: session, skipped: false, at: date) }
            if session.currentStep != nil, let rest = step.plannedRestSeconds, rest > 0 {
                setRest(session, seconds: rest, at: date)
            }
        }
        return finished
    }

    func completeActiveWorkoutStep(_ step: ActiveWorkoutStep, at date: Date = .now) throws {
        guard let session = editableSession(for: step) else { return }
        try change(session, at: date) { resolve(step, in: session, skipped: false, at: date) }
    }

    func skipActiveWorkoutStep(_ step: ActiveWorkoutStep, at date: Date = .now) throws {
        guard let session = editableSession(for: step) else { return }
        try change(session, at: date) { resolve(step, in: session, skipped: true, at: date) }
    }

    // Feedback and the optional skip belong to the same checked save.
    func saveWorkoutFeedback(_ entry: MovementFeedbackEntry, for session: ActiveWorkoutSession,
                             step: ActiveWorkoutStep, skip: Bool) throws {
        guard step.session === session, session.status == .inProgress,
              !skip || editableSession(for: step) != nil else { throw WorkoutWriteError.invalidStep }
        let date = Date.now
        try change(session, at: date) {
            context.insert(entry)
            context.insert(ActivityEvent(type: .movementFeedbackLogged))
            if skip { resolve(step, in: session, skipped: true, at: date) }
        }
    }

    private func resolve(_ step: ActiveWorkoutStep, in session: ActiveWorkoutSession, skipped: Bool, at date: Date) {
        clearRest(session)
        if !skipped {
            step.startedAt = step.startedAt ?? date
            if step.actualDurationSeconds == nil, step.timerAccumulatedSeconds > 0 {
                step.actualDurationSeconds = step.timerAccumulatedSeconds
            }
            if step.type.supportsSets, step.completedSets == 0 { step.completedSets = step.plannedSetCount }
        }
        step.statusRaw = skipped ? ActiveWorkoutStepStatus.skipped.rawValue : ActiveWorkoutStepStatus.completed.rawValue
        step.completedAt = skipped ? nil : date
        step.skippedAt = skipped ? date : nil
        step.updatedAt = date
        let steps = session.orderedSteps
        let current = steps.firstIndex { $0.id == step.id } ?? session.currentStepIndex
        let next = steps.indices.first { $0 > current && !steps[$0].isResolved }
            ?? steps.firstIndex { !$0.isResolved }
        select(next ?? steps.count, in: session, at: date)
    }

    // MARK: - Timer transitions and recovery

    func startActiveStepTimer(_ step: ActiveWorkoutStep, at date: Date = .now) throws {
        guard let session = editableSession(for: step), !step.timerIsRunning else { return }
        try change(session, at: date, pausingOthers: true) {
            stopTimers(session, at: date)
            clearRest(session)
            step.statusRaw = ActiveWorkoutStepStatus.active.rawValue
            step.startedAt = step.startedAt ?? date
            step.timerStartedAt = date
            step.timerIsRunning = true
            step.updatedAt = date
        }
    }

    func pauseActiveStepTimer(_ step: ActiveWorkoutStep, at date: Date = .now) throws {
        guard let session = editableSession(for: step), step.timerIsRunning else { return }
        try change(session, at: date) { stopTimers(session, at: date) }
    }

    func resetActiveStepTimer(_ step: ActiveWorkoutStep, at date: Date = .now) throws {
        guard let session = editableSession(for: step) else { return }
        try change(session, at: date) {
            stopTimers(session, at: date)
            step.timerAccumulatedSeconds = 0
            step.actualDurationSeconds = nil
            step.updatedAt = date
        }
    }

    private func stopClocks(_ session: ActiveWorkoutSession, at date: Date) {
        stopTimers(session, at: date)
        session.accumulatedActiveSeconds = session.elapsedSeconds(at: date)
        session.activeSegmentStartedAt = nil
    }

    private func stopTimers(_ session: ActiveWorkoutSession, except keep: UUID? = nil, at date: Date) {
        let currentID = session.currentStep?.id
        for step in session.steps where step.id != keep && (step.timerIsRunning || step.timerStartedAt != nil) {
            // Old navigation demoted a step and stamped updatedAt without
            // stopping its timer. Do not credit hours spent on another step.
            let stop = step.id != currentID && step.status == .pending ? min(step.updatedAt, date) : date
            step.timerAccumulatedSeconds = step.timerElapsedSeconds(at: stop)
            step.timerStartedAt = nil
            step.timerIsRunning = false
            step.actualDurationSeconds = step.timerAccumulatedSeconds
            step.updatedAt = date
        }
    }

    private func pauseOtherExecutions(except selected: ActiveWorkoutSession?, at date: Date,
                                      rollback: CheckedWriteRollback) throws {
        for other in try context.fetch(FetchDescriptor<ActiveWorkoutSession>())
            where other.id != selected?.id && other.isResumable {
            if other.status == .inProgress {
                try requireCurrentExecution(other)
                rollback.captureExecution(other)
                pause(other, at: date)
            } else if other.steps.contains(where: { $0.timerIsRunning || $0.timerStartedAt != nil }) {
                try requireCurrentExecution(other)
                rollback.captureExecution(other)
                stopTimers(other, at: date)
            }
        }
    }

    /// Repair legacy off-screen clocks on entry, without writing on each tick.
    /// A valid current timer continues from its persisted start timestamp.
    func recoverActiveWorkout(_ session: ActiveWorkoutSession, at date: Date = .now) throws {
        guard session.isResumable else { return }
        try requireCurrentExecution(session)
        try checkedWrite { rollback in
            rollback.captureExecution(session)
            let current = session.currentStep
            var keep: UUID?
            if session.status == .inProgress {
                try pauseOtherExecutions(except: session, at: date, rollback: rollback)
                // A clock correction can put a persisted start in the future.
                // Rebase that segment once so the clock can advance immediately.
                if let start = session.activeSegmentStartedAt, start > date {
                    session.activeSegmentStartedAt = date
                }
                if let current, !current.isResolved, current.timerIsRunning, let start = current.timerStartedAt {
                    keep = current.id
                    if start > date { current.timerStartedAt = date }
                }
                if let start = session.restStartedAt, start > date,
                   let remaining = session.remainingRestSeconds(at: date) {
                    session.restStartedAt = date
                    session.restEndsAt = date.addingTimeInterval(Double(remaining))
                }
            }
            stopTimers(session, except: keep, at: date)
            if let index = session.selectedStepIndex, index != session.currentStepIndex {
                session.currentStepIndex = index
                if let current, current.status == .pending {
                    current.statusRaw = ActiveWorkoutStepStatus.active.rawValue
                }
            }
        }
    }

    func startRestTimer(for session: ActiveWorkoutSession, seconds: Int, at date: Date = .now) throws {
        guard session.status == .inProgress else { return }
        try change(session, at: date) {
            stopTimers(session, at: date)
            setRest(session, seconds: seconds, at: date)
        }
    }

    private func setRest(_ session: ActiveWorkoutSession, seconds: Int, at date: Date) {
        let duration = min(max(seconds, 1), 3600)
        session.restStartedAt = date
        session.restDurationSeconds = duration
        session.restEndsAt = date.addingTimeInterval(Double(duration))
    }

    func adjustRestTimer(for session: ActiveWorkoutSession, by seconds: Int, at date: Date = .now) throws {
        guard session.status == .inProgress, let remaining = session.remainingRestSeconds(at: date) else { return }
        try change(session, at: date) {
            let adjusted = min(max(remaining + min(max(seconds, -3600), 3600), 0), 3600)
            let elapsed = max((session.restDurationSeconds ?? remaining) - remaining, 0)
            session.restDurationSeconds = max(elapsed + adjusted, 1)
            session.restEndsAt = date.addingTimeInterval(Double(adjusted))
        }
    }

    func clearRestTimer(for session: ActiveWorkoutSession, at date: Date = .now) throws {
        guard session.status == .inProgress else { return }
        try change(session, at: date) { clearRest(session) }
    }

    private func clearRest(_ session: ActiveWorkoutSession) {
        session.restStartedAt = nil
        session.restEndsAt = nil
        session.restDurationSeconds = nil
    }

    private func executionSets(from session: ActiveWorkoutSession) -> [ExerciseSet] {
        var result: [ExerciseSet] = []
        for step in session.orderedSteps {
            let snapshots = step.recordedSets
            if !snapshots.isEmpty {
                // Include sets actually recorded even if the remaining sets
                // were skipped or the workout was finished before this step.
                for snapshot in snapshots where snapshot.reps != nil {
                    guard let reps = snapshot.reps, reps >= 0 else { continue }
                    let record = ExerciseSet(
                        exerciseName: step.title, exerciseIDSnapshot: step.exerciseIDSnapshot,
                        reps: reps, weightKilograms: snapshot.weight, order: result.count
                    )
                    record.individuallyRecorded = snapshot.individuallyRecorded
                    result.append(record)
                }
            } else if step.completedSets > 0 || step.status == .completed {
                // Compatibility with pre-snapshot executions and whole-step
                // confirmation. Never count these as precise individual sets.
                guard let reps = step.actualReps ?? step.plannedReps, reps >= 0 else { continue }
                for _ in 0..<max(step.completedSets, 1) {
                    let record = ExerciseSet(
                        exerciseName: step.title, exerciseIDSnapshot: step.exerciseIDSnapshot,
                        reps: reps, weightKilograms: step.actualWeightKilograms ?? step.plannedWeightKilograms,
                        order: result.count
                    )
                    record.individuallyRecorded = false
                    result.append(record)
                }
            }
        }
        return result
    }

    private func fetchActiveWorkoutModels<T: PersistentModel>(
        _ descriptor: FetchDescriptor<T>
    ) -> [T] {
        (try? context.fetch(descriptor)) ?? []
    }
}
