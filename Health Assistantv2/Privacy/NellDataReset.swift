import Foundation
import SwiftData

enum NellDataResetError: Error {
    case unfinishedWorkout, pendingChanges, multipleWindows, recordCountChanged
}

/// A generation fence for operations whose result arrives after a reset.
/// All mutations and checks happen on the main actor.
@MainActor
enum NellLocalDataGeneration {
    private(set) static var current = UUID()
    static func advance() {
        current = UUID()
        HealthSync.shared.reset()
    }
}

@MainActor
enum NellDataReset {
    static func hasUnfinishedWorkout(context: ModelContext) throws -> Bool {
        try context.fetch(FetchDescriptor<ActiveWorkoutSession>()).contains {
            // Unknown status fails closed as an unfinished workout.
            $0.status != .completed && $0.status != .abandoned
        }
    }

    static func recordCount(context: ModelContext) throws -> Int {
        try NellExportGroup.allCases.reduce(0) { count, group in
            try count + NellDataExport.count(group, context: context)
        }
    }

    /// Logical erasure of the committed records, not secure disk wiping.
    /// No suspension between validation, deletion and the single save. Reject
    /// unrelated pending edits; rollback on any error without dropping a draft.
    /// The injection point permits a deterministic failing-save unit test.
    @discardableResult
    static func eraseRecords(context: ModelContext, expectedCount: Int,
                             save: (ModelContext) throws -> Void = { try $0.save() }) throws -> Int {
        guard !context.hasChanges else { throw NellDataResetError.pendingChanges }
        guard try !hasUnfinishedWorkout(context: context) else {
            throw NellDataResetError.unfinishedWorkout
        }
        let count = try recordCount(context: context)
        guard count == expectedCount else { throw NellDataResetError.recordCountChanged }
        let originalAutosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = originalAutosave }
        do {
            // Explicit child-first deletion also includes orphaned rows; do
            // not rely solely on cascade relationships for legacy records.
            try delete(ExerciseSet.self, context: context)
            try delete(ActiveWorkoutStep.self, context: context)
            try delete(WorkoutStep.self, context: context)
            try delete(EquipmentItem.self, context: context)
            try delete(MovementFeedbackEntry.self, context: context)
            try delete(WorkoutSession.self, context: context)
            try delete(ActiveWorkoutSession.self, context: context)
            try delete(WorkoutPlan.self, context: context)
            try delete(WorkoutLocation.self, context: context)
            try delete(Meal.self, context: context)
            try delete(SleepEntry.self, context: context)
            try delete(DailyCheckIn.self, context: context)
            try delete(DailyRollup.self, context: context)
            try delete(ScreenTimeSnapshot.self, context: context)
            try delete(ActivityEvent.self, context: context)
            try delete(HealthConsideration.self, context: context)
            try delete(BodyMetricEntry.self, context: context)
            try delete(NellCycleDay.self, context: context)
            try delete(HealthProfile.self, context: context)
            try save(context)
            return count
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func delete<T: PersistentModel>(_ type: T.Type, context: ModelContext) throws {
        for row in try context.fetch(FetchDescriptor<T>()) {
            context.delete(row)
        }
    }

    /// Only call after the database save succeeded. Discard the old shell and
    /// its in-memory chat/proposals by returning to onboarding. Preserve App
    /// Lock, appearance, credentials and usage accounting; these are not
    /// erased health records. Users manage credentials separately.
    static func finish(defaults: UserDefaults = .standard) {
        clearPersonalPreferences(defaults: defaults)
        if defaults === UserDefaults.standard {
            NellLocalDataGeneration.advance()
            NellAIConnection.disconnect()
            NellWorkoutActivityCoordinator.shared.reconcile(nil, mayStart: false)
        } else {
            NellAIConnection.disconnect(defaults: defaults)
        }
        defaults.set(false, forKey: "nell.onboarding.completed")
    }

    static func clearPersonalPreferences(defaults: UserDefaults) {
        for key in ["nell.profile.displayName", "nell.profile.goals",
                    "nell.profile.trainingContext", "nell.profile.movementNotes",
                    "nell.profile.swiftDataMigrationVersion",
                    "nell.workout.liveActivity.enabled", "nell.workout.liveActivity.revealNames",
                    "nell.music.spotifyPlaylist"] {
            defaults.removeObject(forKey: key)
        }
    }
}
