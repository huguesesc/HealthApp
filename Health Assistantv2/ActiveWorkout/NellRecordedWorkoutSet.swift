import Foundation

/// Immutable values at the moment the user confirms an individual set.
/// The ordinal is the within-step position, not an index into a future plan.
struct NellRecordedWorkoutSet: Codable, Equatable {
    let ordinal: Int
    let reps: Int?
    let weight: Double?
    let individuallyRecorded: Bool
}
