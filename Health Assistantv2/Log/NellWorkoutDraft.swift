import Foundation

struct NellWorkoutSetDraft: Equatable {
    var name = ""
    var reps = ""
    var load = ""

    func validated() throws -> WorkoutSetProposal {
        guard !name.trimmed.isEmpty, name.trimmed.utf8.count <= 200 else {
            throw NellDraftError("Enter a short exercise name.")
        }
        guard let count = try NellDraftNumber.whole(reps, in: 1...10_000, field: "reps") else {
            throw NellDraftError("Enter how many reps you completed.")
        }
        let weight = try NellDraftNumber.decimal(load, field: "load")
        if let weight, weight > 2_000 {
            throw NellDraftError("Enter a load from 0 to 2000 kg, or leave it blank.")
        }
        return WorkoutSetProposal(exercise: name.trimmed, reps: count, weightKilograms: weight)
    }
}

/// Keep raw text independent of SwiftData. Build fresh models on each attempt,
/// including after a rollback has detached the previous graph.
struct NellWorkoutDraft: Equatable {
    var description = ""
    var type = ""
    var effort: Int?
    var duration = ""
    var sets: [NellWorkoutSetDraft] = []
    var pending = NellWorkoutSetDraft()

    mutating func addSet() throws {
        guard sets.count < 200 else { throw NellDraftError("A workout can contain up to 200 sets.") }
        _ = try pending.validated()
        sets.append(pending)
        pending = NellWorkoutSetDraft()
    }

    @MainActor func session() throws -> WorkoutSession {
        guard pending == NellWorkoutSetDraft() else {
            throw NellDraftError("Add the unfinished set or clear its fields before saving.")
        }
        let minutes = try NellDraftNumber.whole(duration, in: 1...1_440, field: "duration in minutes")
        let rows = try sets.map { try $0.validated() }
        let proposal = WorkoutProposal(type: type.trimmed, perceivedEffort: effort,
                                       durationMinutes: minutes, sets: rows)
        guard NellCoachProposalValidation.workout(proposal) else {
            throw NellDraftError("Enter a short workout type and check the effort and sets.")
        }
        return WorkoutSession(type: proposal.type, durationMinutes: minutes, perceivedEffort: effort,
            sets: rows.enumerated().map { index, row in
                ExerciseSet(exerciseName: row.exercise, reps: row.reps,
                            weightKilograms: row.weightKilograms, order: index)
            })
    }

    mutating func apply(_ result: ParsedWorkout, requestedFor original: Self) throws {
        guard self == original else {
            throw NellDraftError("Your workout changed. No fields were replaced. Review your draft or try again.")
        }
        let proposal = WorkoutProposal(type: result.type, perceivedEffort: result.perceivedEffort,
            durationMinutes: result.durationMinutes, sets: result.sets.map {
                WorkoutSetProposal(exercise: $0.exerciseName, reps: $0.reps, weightKilograms: $0.weightKilograms)
            })
        guard NellCoachProposalValidation.workout(proposal) else {
            throw NellDraftError("The suggested workout contained invalid values. Review your draft or enter it manually.")
        }
        // Fill only empty fields. Never replace a prior manual set or duplicate it.
        var next = self
        if next.type.trimmed.isEmpty { next.type = result.type.trimmed }
        if next.effort == nil { next.effort = result.perceivedEffort }
        if next.duration.trimmed.isEmpty, let minutes = result.durationMinutes { next.duration = String(minutes) }
        if next.sets.isEmpty && next.pending == NellWorkoutSetDraft() {
            next.sets = try result.sets.map { set in
                let load = set.weightKilograms.map { $0.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
                    .grouping(.never).precision(.fractionLength(0...15))) } ?? ""
                let row = NellWorkoutSetDraft(name: set.exerciseName.trimmed, reps: String(set.reps), load: load)
                guard try row.validated().weightKilograms == set.weightKilograms else {
                    throw NellDraftError("Check the suggested load and enter it manually.")
                }
                return row
            }
        }
        self = next
    }
}
