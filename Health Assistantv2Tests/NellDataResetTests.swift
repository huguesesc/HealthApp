import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellDataResetTests {
    private enum InjectedFailure: Error { case save }

    private func seed(_ context: ModelContext) throws {
        let workout = WorkoutSession(type: "Synthetic strength", sets: [
            ExerciseSet(exerciseName: "Squat", reps: 10)
        ])
        context.insert(workout)
        context.insert(ExerciseSet(exerciseName: "Orphan set", reps: 2))
        let plan = WorkoutPlan(title: "Synthetic plan")
        context.insert(plan)
        context.insert(WorkoutStep(order: 0, type: .exercise, title: "Squat", plan: plan))
        let session = ActiveWorkoutSession(status: .completed, titleSnapshot: "Synthetic session")
        context.insert(session)
        let step = ActiveWorkoutStep(order: 0, type: .exercise, title: "Squat", status: .completed, session: session)
        context.insert(step)
        context.insert(MovementFeedbackEntry(sessionIDSnapshot: session.id,
            sessionTitleSnapshot: session.titleSnapshot, stepIDSnapshot: step.id,
            stepTitleSnapshot: step.title, stepOrderSnapshot: 0, signal: .uncomfortable))
        let location = WorkoutLocation(name: "Synthetic location")
        context.insert(location)
        context.insert(EquipmentItem(name: "Dumbbell", location: location))
        context.insert(Meal(rawText: "Synthetic food"))
        context.insert(SleepEntry())
        context.insert(DailyCheckIn())
        context.insert(DailyRollup(date: .now))
        context.insert(ScreenTimeSnapshot(exceededLimit: false))
        context.insert(ActivityEvent(type: .mealLogged))
        context.insert(HealthProfile())
        context.insert(HealthConsideration(title: "Synthetic", userDescription: "Synthetic note"))
        context.insert(BodyMetricEntry(weightKilograms: 70))
        context.insert(NellCycleDay(dayKey: "2026-01-01", flow: .light, symptoms: [], note: nil))
        try context.save()
    }

    @Test func eraseAllEntitiesAndOrphansInOneCommittedReset() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        try seed(context)
        let count = try NellDataReset.recordCount(context: context)
        #expect(count == 20)
        let removed = try NellDataReset.eraseRecords(context: context, expectedCount: count)
        #expect(removed == count)
        let fresh = ModelContext(controller.container)
        for group in NellExportGroup.allCases {
            #expect(try NellDataExport.count(group, context: fresh) == 0)
        }
    }

    @Test func failedSaveRollsBackAllDeletionAndRelationships() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        try seed(context)
        let count = try NellDataReset.recordCount(context: context)
        #expect(throws: InjectedFailure.self) {
            try NellDataReset.eraseRecords(context: context, expectedCount: count) { _ in
                throw InjectedFailure.save
            }
        }
        #expect(!context.hasChanges)
        let fresh = ModelContext(controller.container)
        #expect(try NellDataReset.recordCount(context: fresh) == count)
        #expect(try fresh.fetch(FetchDescriptor<WorkoutSession>()).first?.sets.count == 1)
    }

    @Test func activeOrUnknownStatusPreventsReset() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let session = ActiveWorkoutSession(status: .paused, titleSnapshot: "Paused")
        context.insert(session)
        context.insert(Meal(rawText: "Keep me"))
        try context.save()
        #expect(throws: NellDataResetError.self) {
            try NellDataReset.eraseRecords(context: context, expectedCount: 2)
        }
        session.statusRaw = "future-unknown-state"
        try context.save()
        #expect(throws: NellDataResetError.self) {
            try NellDataReset.eraseRecords(context: context, expectedCount: 2)
        }
        #expect(try NellDataReset.recordCount(context: context) == 2)
    }

    @Test func changedInventoryOrPendingEditPreventsErasure() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        context.insert(Meal(rawText: "Keep me"))
        try context.save()
        #expect(throws: NellDataResetError.self) {
            try NellDataReset.eraseRecords(context: context, expectedCount: 0)
        }
        context.insert(Meal(rawText: "Pending"))
        #expect(throws: NellDataResetError.self) {
            try NellDataReset.eraseRecords(context: context, expectedCount: 2)
        }
        #expect(context.hasChanges)
        context.rollback()
        #expect(try NellDataReset.recordCount(context: context) == 1)
    }

    @Test func resetClearsPersonalDraftsButPreservesSecurityAndBudgetPreferences() throws {
        let name = "nell.test.reset." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("Synthetic person", forKey: "nell.profile.displayName")
        defaults.set("Synthetic note", forKey: "nell.profile.movementNotes")
        defaults.set(1, forKey: "nell.profile.swiftDataMigrationVersion")
        defaults.set(true, forKey: "nell.onboarding.completed")
        defaults.set(true, forKey: "nell.workout.liveActivity.enabled")
        defaults.set(true, forKey: NellPrivacyPreferences.lockKey)
        defaults.set(500, forKey: NellAIConnection.monthlyBudgetKey)
        try NellAIConnection.authorize(.anthropic, savedContext: true, defaults: defaults)
        NellDataReset.finish(defaults: defaults)
        #expect(defaults.object(forKey: "nell.profile.displayName") == nil)
        #expect(defaults.object(forKey: "nell.profile.movementNotes") == nil)
        #expect(defaults.object(forKey: "nell.profile.swiftDataMigrationVersion") == nil)
        #expect(!defaults.bool(forKey: "nell.onboarding.completed"))
        #expect(!defaults.bool(forKey: "nell.workout.liveActivity.enabled"))
        #expect(defaults.bool(forKey: NellPrivacyPreferences.lockKey))
        #expect(NellAIConnection.budgetCents(defaults: defaults) == 500)
        #expect(NellAIConnection.consent(defaults: defaults) == nil)
    }
}
