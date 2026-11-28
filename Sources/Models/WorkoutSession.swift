import Foundation
import SwiftData

/// A single workout, made up of one or more exercise sets.
@Model
final class WorkoutSession {
    var date: Date
    var type: String           // e.g. "Push", "Run", "Mobility"
    var durationMinutes: Int?
    /// Rate of perceived exertion, 1–10.
    var perceivedEffort: Int?

    @Relationship(deleteRule: .cascade, inverse: \ExerciseSet.session)
    var sets: [ExerciseSet]

    init(date: Date = .now, type: String, durationMinutes: Int? = nil,
         perceivedEffort: Int? = nil, sets: [ExerciseSet] = []) {
        self.date = date
        self.type = type
        self.durationMinutes = durationMinutes
        self.perceivedEffort = perceivedEffort
        self.sets = sets
    }
}

@Model
final class ExerciseSet {
    var exerciseName: String
    var exerciseIDSnapshot: String?
    var reps: Int
    var weightKilograms: Double?
    var order: Int
    /// True for individually confirmed execution sets; false for reconstructed
    /// execution rows. Nil denotes older/manual records with unknown provenance.
    var individuallyRecorded: Bool?

    var session: WorkoutSession?

    init(
        exerciseName: String,
        exerciseIDSnapshot: String? = nil,
        reps: Int,
        weightKilograms: Double? = nil,
        order: Int = 0
    ) {
        self.exerciseName = exerciseName
        self.exerciseIDSnapshot = exerciseIDSnapshot
        self.reps = reps
        self.weightKilograms = weightKilograms
        self.order = order
    }

    var exerciseID: ExerciseID? {
        exerciseIDSnapshot.flatMap(ExerciseID.init(rawValue:))
    }
}
