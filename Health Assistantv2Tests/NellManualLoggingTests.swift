import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellManualLoggingTests {
    private enum Failure: Error { case injected }

    private func failing(_ context: ModelContext) -> HealthDataRepository {
        HealthDataRepository(context: context) { staged in
            #expect(staged.hasChanges)
            throw Failure.injected
        }
    }

    @Test func submissionBlocksReentryAndQueuedTapsButUnlocksAfterFailure() {
        let submission = NellManualSave()
        var writes = 0
        let first = submission.submit {
            writes += 1
            let nested = submission.submit { writes += 1 }
            #expect(!nested)
            throw Failure.injected
        }
        #expect(!first && !submission.blocked && submission.message != nil)
        let retry = submission.submit { writes += 1 }
        let queued = submission.submit { writes += 1 }
        #expect(retry && !queued && submission.saved && submission.message == nil)
        #expect(writes == 2)
    }

    @Test func mealFailureRestoresPriorDayAndKeepsAllInputs() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let repo = HealthDataRepository(context: context)
        let date = Date.now.addingTimeInterval(-172_800)
        let prior = Meal(timestamp: date, rawText: "Earlier")
        prior.calories = 50
        try repo.addMealChecked(prior)
        let rollup = try #require(repo.recentRollups().first)
        rollup.summaryText = "Prior summary"
        rollup.healthStepCount = 100
        try context.save()
        let draft = NellMealLogDraft(text: "Toast", timestamp: date, calories: "120", protein: "2,5",
                                     carbs: "20", fat: "", estimateNote: "Estimate", estimatedDescription: "Toast")
        let submission = NellManualSave()
        let failed = submission.submit { try failing(context).addMealChecked(draft.record()) }
        #expect(!failed && submission.message != nil && !context.hasChanges)
        #expect(draft.text == "Toast" && draft.protein == "2,5" && draft.estimateNote == "Estimate")
        #expect(rollup.totalCalories == 50 && rollup.mealsLogged == 1 && rollup.summaryText == "Prior summary")
        let reader = ModelContext(controller.container)
        #expect(try reader.fetchCount(FetchDescriptor<Meal>()) == 1)
        #expect(try reader.fetchCount(FetchDescriptor<ActivityEvent>()) == 1)
        let retried = submission.submit { try repo.addMealChecked(draft.record()) }
        let repeated = submission.submit { try repo.addMealChecked(draft.record()) }
        #expect(retried && !repeated)
        let fresh = ModelContext(controller.container)
        #expect(try fresh.fetchCount(FetchDescriptor<Meal>()) == 2)
        #expect(try fresh.fetchCount(FetchDescriptor<ActivityEvent>()) == 2)
        let saved = try #require(try fresh.fetch(FetchDescriptor<DailyRollup>()).first)
        #expect(saved.totalCalories == 170 && saved.mealsLogged == 2 && saved.healthStepCount == 100)
        #expect(saved.summaryText == nil)
    }

    @Test func delayedMealEstimateCannotReplaceEditedValuesOrDate() throws {
        let original = NellMealLogDraft(text: "Toast", calories: "80")
        let estimate = MealEstimate(calories: 100, proteinGrams: 3, carbsGrams: 20,
                                    fatGrams: 1, confidence: 0.5)
        var draft = original
        draft.timestamp = original.timestamp.addingTimeInterval(-60)
        let changedDate = draft
        #expect(throws: NellDraftError.self) { try draft.apply(estimate, requestedFor: original) }
        #expect(draft == changedDate)
        draft = original
        draft.protein = "2,5"
        #expect(throws: NellDraftError.self) { try draft.apply(estimate, requestedFor: original) }
        #expect(draft.protein == "2,5" && draft.calories == "80")
        draft = original
        try draft.apply(estimate, requestedFor: original)
        #expect(try draft.record().calories == 100)
        draft.text = "Different meal"
        #expect(throws: NellDraftError.self) { try draft.record() }
    }

    @Test func distinctOpenEditorsProtectTheirOwnInput() {
        let drafts = NellOpenDrafts()
        let meal = NSObject()
        let sleep = NSObject()
        drafts.update(meal, dirty: true)
        drafts.update(sleep, dirty: true)
        drafts.update(meal, dirty: false)
        #expect(drafts.hasChanges)
        drafts.update(sleep, dirty: false)
        #expect(!drafts.hasChanges)
    }

    @Test func failedWorkoutLeavesNoSetsOrEventAndRetryUsesTheEditedDraft() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let submission = NellManualSave()
        var draft = NellWorkoutDraft(description: "Synthetic description", type: "Strength", effort: 4, duration: "30",
                                     sets: [.init(name: "Row", reps: "8", load: "12,5"), .init(name: "Press", reps: "6")])
        let original = draft
        let failed = submission.submit { try failing(context).addWorkoutChecked(draft.session()) }
        #expect(!failed && draft == original && !submission.saved && !context.hasChanges)
        let reader = ModelContext(controller.container)
        #expect(try reader.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<ExerciseSet>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<DailyRollup>()) == 0)
        draft.duration = "31"
        let repo = HealthDataRepository(context: context)
        for _ in 0..<3 {
            _ = submission.submit { try repo.addWorkoutChecked(draft.session()) }
        }
        let fresh = ModelContext(controller.container)
        let sessions = try fresh.fetch(FetchDescriptor<WorkoutSession>())
        let saved = try #require(sessions.first)
        #expect(sessions.count == 1 && saved.durationMinutes == 31 && saved.perceivedEffort == 4)
        #expect(saved.sets.sorted { $0.order < $1.order }.map(\.exerciseName) == ["Row", "Press"])
        #expect(try fresh.fetchCount(FetchDescriptor<ExerciseSet>()) == 2)
        #expect(try fresh.fetchCount(FetchDescriptor<ActivityEvent>()) == 1)
        #expect(try fresh.fetch(FetchDescriptor<DailyRollup>()).first?.workoutType == "Strength")
    }

    @Test func multipleIdenticalCheckInsAreDeliberateAndUnratedFieldsStayMissing() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let draft = NellCheckInDraft(note: "  Synthetic note  ")
        let first = NellManualSave()
        let failed = first.submit { try failing(context).addCheckInChecked(draft.record()) }
        #expect(!failed && first.message != nil && draft.note == "  Synthetic note  ")
        #expect(!context.hasChanges)
        #expect(try context.fetchCount(FetchDescriptor<DailyCheckIn>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
        let repo = HealthDataRepository(context: context)
        for submission in [first, NellManualSave()] {
            for _ in 0..<2 { _ = submission.submit { try repo.addCheckInChecked(draft.record()) } }
        }
        let fresh = ModelContext(controller.container)
        let rows = try fresh.fetch(FetchDescriptor<DailyCheckIn>())
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.note == "Synthetic note" && $0.energy == nil && $0.mood == nil })
        #expect(try fresh.fetchCount(FetchDescriptor<ActivityEvent>()) == 2)
        for invalid in [DailyCheckIn(), DailyCheckIn(note: " "), DailyCheckIn(energy: 0), DailyCheckIn(stress: 6)] {
            #expect(throws: NellDraftError.self) { try repo.addCheckInChecked(invalid) }
        }
    }

    @Test func failedSleepAndCheckInRestoreExistingRollupAndAutosave() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        context.autosaveEnabled = true
        let day = Calendar.current.startOfDay(for: .now)
        let rollup = DailyRollup(date: day, sleepHours: 7.5, sleepQuality: 4, energy: 2, mood: 3,
                                 summaryText: "Earlier", modelUsed: "Original")
        context.insert(rollup)
        try context.save()
        let writer = HealthDataRepository(context: context) { staged in
            #expect(!staged.autosaveEnabled && rollup.summaryText == nil && rollup.modelUsed == nil)
            throw Failure.injected
        }
        #expect(throws: Failure.self) {
            try writer.addSleepChecked(SleepEntry(date: day, perceivedQuality: 1))
        }
        #expect(context.autosaveEnabled && !context.hasChanges)
        #expect(rollup.sleepQuality == 4 && rollup.sleepHours == 7.5)
        #expect(rollup.summaryText == "Earlier" && rollup.modelUsed == "Original")
        #expect(throws: Failure.self) {
            try writer.addCheckInChecked(DailyCheckIn(date: day, energy: 5))
        }
        #expect(context.autosaveEnabled && !context.hasChanges)
        #expect(rollup.energy == 2 && rollup.mood == 3)
        #expect(rollup.summaryText == "Earlier" && rollup.modelUsed == "Original")
        let repo = HealthDataRepository(context: context)
        try repo.addSleepChecked(SleepEntry(date: day, perceivedQuality: 1))
        try repo.addCheckInChecked(DailyCheckIn(date: day, energy: 5))
        let reader = ModelContext(context.container)
        #expect(try reader.fetchCount(FetchDescriptor<ActivityEvent>()) == 2)
        let saved = try #require(try reader.fetch(FetchDescriptor<DailyRollup>()).first)
        #expect(saved.sleepQuality == 1 && saved.sleepHours == nil && saved.energy == 5 && saved.mood == nil)
        #expect(context.autosaveEnabled && !context.hasChanges)
    }

    @Test func overnightSleepRetriesOnWakeDayWithoutInventingRatings() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let midnight = Calendar.current.startOfDay(for: .now).addingTimeInterval(-172_800)
        let bed = midnight.addingTimeInterval(-3600)
        let wake = midnight.addingTimeInterval(7 * 3600)
        let draft = NellSleepDraft(bedtime: bed, wakeTime: wake, naps: "15")
        let submission = NellManualSave()
        let failed = submission.submit { try failing(context).addSleepChecked(draft.record()) }
        #expect(!failed && draft.naps == "15" && draft.bedtime == bed && draft.wakeTime == wake)
        #expect(!context.hasChanges)
        #expect(try context.fetchCount(FetchDescriptor<SleepEntry>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
        for _ in 0..<2 {
            _ = submission.submit { try HealthDataRepository(context: context).addSleepChecked(draft.record()) }
        }
        let fresh = ModelContext(controller.container)
        let rows = try fresh.fetch(FetchDescriptor<SleepEntry>())
        let row = try #require(rows.first)
        #expect(rows.count == 1 && row.date == wake && row.napMinutes == 15)
        #expect(row.tiredness == nil && row.perceivedQuality == nil)
        #expect(try fresh.fetchCount(FetchDescriptor<ActivityEvent>()) == 1)
        let rollup = try #require(try fresh.fetch(FetchDescriptor<DailyRollup>()).first)
        #expect(Calendar.current.isDate(rollup.date, inSameDayAs: wake) && rollup.sleepHours == 8)
    }

    @Test func sleepRequiresMeaningfulInputAndValidDatesAndMinutes() throws {
        let now = Date.now
        for draft in [NellSleepDraft(), NellSleepDraft(bedtime: now), NellSleepDraft(wakeTime: now),
                      NellSleepDraft(bedtime: now, wakeTime: now),
                      NellSleepDraft(bedtime: now, wakeTime: now.addingTimeInterval(-60)),
                      NellSleepDraft(bedtime: now, wakeTime: now.addingTimeInterval(60)),
                      NellSleepDraft(quality: 0), NellSleepDraft(tiredness: 6)] {
            #expect(throws: NellDraftError.self) { try draft.record(now: now) }
        }
        for invalid in ["NaN", "1.5", "-1", "1441", "2h"] {
            #expect(throws: NellDraftError.self) { try NellSleepDraft(quality: 2, naps: invalid).record() }
        }
        #expect(try NellSleepDraft(quality: 5).record().napMinutes == nil)
        #expect(try NellSleepDraft(naps: "0").record().napMinutes == 0)
        #expect(try NellSleepDraft(naps: "1440").record().napMinutes == 1440)
    }

    @Test func measurementRejectsPartialGarbageAndKeepsUnitsThroughRetry() throws {
        for invalid in ["0", "-2", "1,2.3", "NaN", "inf", "1e25", "2 kg", "1000001"] {
            #expect(throws: NellDraftError.self) {
                try NellMeasurementDraft(weight: invalid, height: "170").record(units: .metric)
            }
            #expect(throws: NellDraftError.self) {
                try NellMeasurementDraft(weight: "72", height: invalid).record(units: .metric)
            }
        }
        #expect(throws: NellDraftError.self) { try NellMeasurementDraft().record(units: .metric) }
        #expect(throws: NellDraftError.self) {
            try NellMeasurementDraft(date: Date.now.addingTimeInterval(86_400), weight: "75").record(units: .metric)
        }
        #expect(try NellMeasurementDraft(weight: "70,5").record(units: .metric).heightCentimeters == nil)
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let draft = NellMeasurementDraft(weight: "154,5", height: "65.5", note: "Synthetic measurement")
        let submission = NellManualSave()
        let failed = submission.submit { try failing(context).addBodyMetricChecked(draft.record(units: .imperial)) }
        #expect(!failed && !context.hasChanges && draft.weight == "154,5" && draft.height == "65.5")
        #expect(try context.fetchCount(FetchDescriptor<BodyMetricEntry>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
        let repo = HealthDataRepository(context: context)
        for _ in 0..<2 { _ = submission.submit { try repo.addBodyMetricChecked(draft.record(units: .imperial)) } }
        let fresh = ModelContext(controller.container)
        let rows = try fresh.fetch(FetchDescriptor<BodyMetricEntry>())
        let row = try #require(rows.first)
        #expect(rows.count == 1 && row.note == draft.note)
        #expect(row.weightKilograms == 154.5 / 2.204_622_621_8 && row.heightCentimeters == 65.5 * 2.54)
        let events = try fresh.fetch(FetchDescriptor<ActivityEvent>())
        #expect(events.count == 1 && events.first?.detail == nil)
    }

    @Test func cycleRollbackPreservesExistingDayAndEditingDoesNotLogTwice() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let repo = HealthDataRepository(context: context)
        var profile = NellPersonalHealthDraft()
        profile.cycleTracking = true
        try repo.savePersonalHealth(profile)
        let day = NellCycleDate.key(for: .now)
        #expect(throws: Failure.self) {
            try failing(context).saveCycleDay(dayKey: day, flow: .light, symptoms: [], note: "First")
        }
        #expect(try repo.cycleDays().isEmpty)
        #expect(repo.recentEvents().isEmpty)
        try repo.saveCycleDay(dayKey: day, flow: .light, symptoms: [], note: "First")
        let original = try #require(repo.cycleDays().first)
        #expect(throws: Failure.self) {
            try failing(context).saveCycleDay(dayKey: day, flow: .moderate, symptoms: [.fatigue], note: "Edited")
        }
        #expect(!context.hasChanges && original.flow == .light && original.note == "First")
        try repo.saveCycleDay(dayKey: day, flow: .moderate, symptoms: [.fatigue], note: "Edited")
        let fresh = HealthDataRepository(context: ModelContext(controller.container))
        let rows = try fresh.cycleDays()
        #expect(rows.count == 1 && rows.first?.id == original.id && rows.first?.note == "Edited")
        #expect(fresh.recentEvents().count == 1 && fresh.recentEvents().first?.detail == nil)
    }

    @Test func pendingEditsAreNeitherSavedNorRolledBack() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let repo = HealthDataRepository(context: context)
        let pending = Meal(rawText: "Unrelated change")
        context.insert(pending)
        #expect(throws: NellCheckedWriteError.self) { try repo.addMealChecked(Meal(rawText: "New")) }
        #expect(throws: NellCheckedWriteError.self) { try repo.addBodyMetricChecked(BodyMetricEntry(weightKilograms: 70)) }
        #expect(context.hasChanges && pending.modelContext === context)
        #expect(try ModelContext(controller.container).fetchCount(FetchDescriptor<Meal>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
        context.rollback()
    }

    @Test func feedbackSkipAndEventAreAtomicAndRetryOnlyAdvancesOnce() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let repo = HealthDataRepository(context: context)
        let plan = WorkoutPlan(title: "Synthetic")
        try repo.addWorkoutPlan(plan)
        for index in 0..<2 {
            try repo.addWorkoutStep(WorkoutStep(order: index, type: .exercise, title: "Row", sets: 2, reps: 8), to: plan)
        }
        let session = try #require(try repo.startActiveWorkout(from: plan))
        let step = try #require(session.currentStep)
        let submission = NellManualSave()
        let note = "Synthetic adjustment"
        for (index, writer) in [failing(context), repo, repo].enumerated() {
            let committed = submission.submit {
                try writer.addMovementFeedback(for: session, step: step, setNumber: 1, signal: .equipmentIssue,
                    bodyArea: nil, side: nil, impact: .stoppedExercise, action: .skippedStep, note: note)
            }
            #expect(committed == (index == 1))
            if index == 0 {
                #expect(!context.hasChanges && step.status == .active && session.currentStepIndex == 0)
                #expect(repo.movementFeedback(for: session).isEmpty && repo.recentEvents().isEmpty)
            }
        }
        let fresh = ModelContext(controller.container)
        let rows = try fresh.fetch(FetchDescriptor<MovementFeedbackEntry>())
        #expect(rows.count == 1 && rows.first?.note == note)
        #expect(try fresh.fetch(FetchDescriptor<ActiveWorkoutSession>()).first?.currentStepIndex == 1)
        let events = try fresh.fetch(FetchDescriptor<ActivityEvent>())
        #expect(events.count == 1 && events.first?.type == .movementFeedbackLogged && events.first?.detail == nil)
    }

    @Test func activeWorkoutDoesNotDefaultToPlannedEffortOrSilentlyClampInvalidSets() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let repo = HealthDataRepository(context: context)
        let plan = WorkoutPlan(title: "Synthetic", targetEffort: 7)
        try repo.addWorkoutPlan(plan)
        try repo.addWorkoutStep(WorkoutStep(order: 0, type: .exercise, title: "Row", sets: 2, reps: 8), to: plan)
        let session = try #require(try repo.startActiveWorkout(from: plan))
        let step = try #require(session.currentStep)
        #expect(ActiveWorkoutFinishDraft(session: session).effort == nil)
        #expect(throws: NellDraftError.self) {
            try repo.completeActiveWorkoutSet(step, reps: -1, weightKilograms: 5)
        }
        #expect(throws: NellDraftError.self) {
            try repo.completeActiveWorkoutSet(step, reps: 8, weightKilograms: .infinity)
        }
        #expect(step.completedSets == 0 && step.recordedSets.isEmpty && !context.hasChanges)
        step.completedSetRecordsJSON = "unreadable synthetic data"
        try context.save()
        #expect(throws: NellDraftError.self) {
            try repo.completeActiveWorkoutSet(step, reps: 8, weightKilograms: 10)
        }
        #expect(step.completedSetRecordsJSON == "unreadable synthetic data")
        #expect(step.completedSets == 0 && !context.hasChanges)
    }

    @Test func failedConsiderationEditRestoresTheSavedRecord() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let repo = HealthDataRepository(context: context)
        let entry = HealthConsideration(title: "Original", userDescription: "Synthetic")
        try repo.addConsideration(entry)
        #expect(throws: Failure.self) {
            try failing(context).updateConsideration(entry) {
                entry.title = "Edited"
                entry.userDescription = "Changed"
            }
        }
        #expect(entry.title == "Original" && entry.userDescription == "Synthetic" && !context.hasChanges)
        try repo.updateConsideration(entry) { entry.title = "Edited" }
        let fresh = ModelContext(controller.container)
        #expect(try fresh.fetch(FetchDescriptor<HealthConsideration>()).first?.title == "Edited")
        #expect(try fresh.fetchCount(FetchDescriptor<ActivityEvent>()) == 1)
    }
}
