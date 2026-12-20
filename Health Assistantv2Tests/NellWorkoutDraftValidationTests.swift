import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellWorkoutDraftValidationTests {
    @Test func optionalMinutesAndLoadKeepMissingDistinctFromZero() throws {
        var draft = NellWorkoutDraft(type: "Walk")
        #expect(try draft.session().durationMinutes == nil)
        #expect(try draft.session().perceivedEffort == nil)
        for minutes in ["1", "1440"] {
            draft.duration = minutes
            #expect(try draft.session().durationMinutes == Int(minutes))
        }
        for invalid in ["0", "-1", "1441", "+1", "1.5", "12 min", "9999999999999999999999"] {
            draft.duration = invalid
            #expect(throws: NellDraftError.self) { try draft.session() }
        }
        let cases: [(String, Double?)] = [("", nil), ("0", 0), ("12,5", 12.5), (" 12.5 ", 12.5), ("2000", 2000)]
        for (text, expected) in cases {
            let set = NellWorkoutSetDraft(name: "Row", reps: "8", load: text)
            #expect(try set.validated().weightKilograms == expected)
        }
    }

    @Test func incompleteOrInvalidSetsAreNeverDropped() throws {
        var draft = NellWorkoutDraft(type: "Strength")
        draft.pending = NellWorkoutSetDraft(name: "Row", reps: "8", load: "12,5")
        #expect(throws: NellDraftError.self) { try draft.session() }
        try draft.addSet()
        #expect(draft.pending == NellWorkoutSetDraft())
        for invalid in ["NaN", "inf", "1e2", "-1", "12 kg", "1,2.3", "2000.1", "1 000", "."] {
            draft.pending = NellWorkoutSetDraft(name: "Row", reps: "8", load: invalid)
            let original = draft
            #expect(throws: NellDraftError.self) { try draft.addSet() }
            #expect(draft == original)
        }
        for reps in ["", "0", "-1", "1,5", "10001", "8x", "99999999999999999999"] {
            draft.pending = NellWorkoutSetDraft(name: "Row", reps: reps)
            #expect(throws: NellDraftError.self) { try draft.addSet() }
        }
        draft.pending = NellWorkoutSetDraft(name: "Row", reps: "10000")
        try draft.addSet()
        let sets = try draft.session().sets.sorted { $0.order < $1.order }
        #expect(sets.count == 2)
        #expect(sets.first?.weightKilograms == 12.5)
        #expect(sets.last?.weightKilograms == nil)
    }

    @Test func delayedResponseCannotReplaceAnyEdit() throws {
        let original = NellWorkoutDraft(description: "Synthetic session")
        let result = ParsedWorkout(type: "Row", perceivedEffort: nil,
            sets: [.init(exerciseName: "Row", reps: 8, weightKilograms: 12.5)], durationMinutes: 25)
        let edits: [(inout NellWorkoutDraft) -> Void] = [
            { $0.description += "!" }, { $0.type = "Run" }, { $0.effort = 3 },
            { $0.duration = "5" }, { $0.pending.load = "10" }, { $0.pending.reps = "7" },
            { $0.pending.name = "Bench" }, { $0.sets.append(.init(name: "Squat", reps: "5")) }
        ]
        for edit in edits {
            var draft = original
            edit(&draft)
            let edited = draft
            #expect(throws: NellDraftError.self) { try draft.apply(result, requestedFor: original) }
            #expect(draft == edited)
        }
        var fresh = original
        try fresh.apply(result, requestedFor: original)
        #expect(fresh.effort == nil)
        #expect(try fresh.session().durationMinutes == 25)
        #expect(try fresh.session().sets.first?.weightKilograms == 12.5)
    }

    @Test func extractionAndProposalsRejectInvalidValuesWithoutPartialApplication() {
        let original = NellWorkoutDraft(description: "Synthetic")
        for set in [ParsedSet(exerciseName: " ", reps: 1), .init(exerciseName: "Row", reps: 0),
                    .init(exerciseName: "Row", reps: 5, weightKilograms: .nan),
                    .init(exerciseName: "Row", reps: 5, weightKilograms: .infinity),
                    .init(exerciseName: "Row", reps: 5, weightKilograms: -1)] {
            var draft = original
            let result = ParsedWorkout(type: "Row", sets: [set])
            #expect(throws: NellDraftError.self) { try draft.apply(result, requestedFor: original) }
            #expect(draft == original)
        }
        for result in [ParsedWorkout(type: "Run", perceivedEffort: 11, sets: []),
                       ParsedWorkout(type: "Run", sets: [], durationMinutes: 0),
                       ParsedWorkout(type: "Run", sets: Array(repeating: ParsedSet(exerciseName: "Row", reps: 1), count: 201))] {
            var draft = original
            #expect(throws: NellDraftError.self) { try draft.apply(result, requestedFor: original) }
            #expect(draft == original)
        }
        #expect(!NellCoachProposalValidation.workout(.init(type: "Row", sets: [.init(exercise: "Row", reps: 0)])))
    }
}
