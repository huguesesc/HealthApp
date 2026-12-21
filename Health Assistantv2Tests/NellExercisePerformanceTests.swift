import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellExercisePerformanceTests {
    @Test func stableIdentitySeparatesDifferentExercisesAndExcludesCurrentSession() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let current = past.addingTimeInterval(60)
        let first = ExerciseSet(exerciseName: "Old display name", exerciseIDSnapshot: "dumbbell.goblet_squat", reps: 8, weightKilograms: 12, order: 0)
        first.individuallyRecorded = true
        let second = ExerciseSet(exerciseName: "Same title", exerciseIDSnapshot: "dumbbell.goblet_squat", reps: 6, weightKilograms: 14, order: 1)
        second.individuallyRecorded = true
        let different = ExerciseSet(exerciseName: "Same title", exerciseIDSnapshot: "barbell.deadlift", reps: 8, weightKilograms: 100, order: 2)
        let reconstructed = ExerciseSet(exerciseName: "Same title", exerciseIDSnapshot: "dumbbell.goblet_squat", reps: 20, weightKilograms: 100, order: 3)
        reconstructed.individuallyRecorded = false
        let workout = WorkoutSession(date: past, type: "Strength", sets: [first, second, different, reconstructed])
        let recent = WorkoutSession(date: current, type: "Current", sets: [ExerciseSet(exerciseName: "Same title", exerciseIDSnapshot: "dumbbell.goblet_squat", reps: 10)])
        context.insert(workout)
        context.insert(recent)
        try context.save()
        let results = NellExercisePerformance.history(title: "New name", exerciseID: "dumbbell.goblet_squat", before: current, workouts: [workout, recent])
        let session = try #require(results.first)
        #expect(results.count == 1)
        #expect(session.sets.count == 3)
        #expect(session.maxWeight == 14)
        #expect(session.bestReps == 8)
        #expect(session.volume == 180)
    }

    @Test func customNamesAreExactAndAmbiguousTermsAreNotMerged() {
        let workout = WorkoutSession(date: .distantPast, type: "Custom", sets: [
            ExerciseSet(exerciseName: "Custom reach", reps: 10),
            ExerciseSet(exerciseName: "Custom reach with load", reps: 12),
            ExerciseSet(exerciseName: "Row", reps: 10)
        ])
        let exact = NellExercisePerformance.history(title: "Custom reach", exerciseID: nil, before: .now, workouts: [workout])
        #expect(exact.first?.sets.count == 1)
        #expect(NellExercisePerformance.history(title: "Row", exerciseID: nil, before: .now, workouts: [workout]).isEmpty)
        #expect(exact.first?.maxWeight == nil)
    }

    @Test func historicalExtremaAndVolumeIgnoreInvalidMeasurementsAndReconstructions() throws {
        let rows = [
            NellHistoricalSet(ordinal: 1, reps: 12, weight: 5.25, individuallyRecorded: nil),
            NellHistoricalSet(ordinal: 2, reps: 99, weight: 500, individuallyRecorded: false),
            NellHistoricalSet(ordinal: 3, reps: -1, weight: .infinity, individuallyRecorded: true),
            NellHistoricalSet(ordinal: 4, reps: 8, weight: .nan, individuallyRecorded: true)
        ]
        let workout = WorkoutSession(type: "Custom")
        let session = NellExercisePerformanceSession(id: workout.persistentModelID,
            date: workout.date, workout: workout.type, sets: rows)
        #expect(session.maxWeight == 5.25 && session.bestReps == 12 && session.volume == 63)
        #expect(session.summary.weightedCount == 1 && session.summary.included == 3)
        #expect(NellExercisePerformance.setLabel(reps: -1, weight: -40) == "Reps unknown")
    }
}
