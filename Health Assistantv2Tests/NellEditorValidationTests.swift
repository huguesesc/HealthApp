import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellEditorValidationTests {
    @Test func profileAvailabilityPreservesMissingValuesAndChecksBothEndpoints() throws {
        var draft = NellProfileDraft(nil)
        try draft.validate()
        for (days, minutes) in [(1, 10), (7, 180)] {
            draft.weeklyTrainingDays = days
            draft.preferredSessionMinutes = minutes
            try draft.validate()
        }
        for (days, minutes) in [(0, 10), (8, 10), (1, 9), (1, 181)] {
            draft.weeklyTrainingDays = days
            draft.preferredSessionMinutes = minutes
            #expect(throws: NellDraftError.self) { try draft.validate() }
        }
        draft.weeklyTrainingDays = nil
        draft.preferredSessionMinutes = nil
        draft.primaryGoalRaw = "unrecognized"
        #expect(throws: NellDraftError.self) { try draft.validate() }
    }

    @Test func equipmentChecksNamesQuantitiesAndOptionalWeightRange() throws {
        var item = NellEquipmentDraft()
        item.name = "  "
        #expect(throws: NellDraftError.self) { try item.weights() }
        item.name = "Pair"
        let blank = try item.weights()
        #expect(blank.minimum == nil && blank.maximum == nil)
        for quantity in [0, 100] {
            item.quantity = quantity
            #expect(throws: NellDraftError.self) { try item.weights() }
        }
        item.quantity = 99
        item.minimumWeight = "0"
        item.maximumWeight = "2000"
        let limits = try item.weights()
        #expect(limits.minimum == 0 && limits.maximum == 2000)
        item.minimumWeight = "2,75"
        item.maximumWeight = "2.75"
        #expect(try item.weights().minimum == 2.75)
        for invalid in ["2.7", "-1", "nan", "inf", "1e2", "2..5", "2,5.1", "2000.01"] {
            item.maximumWeight = invalid
            #expect(throws: NellDraftError.self) { try item.weights() }
        }
    }

    @Test func newLocationIsAtomicAndRejectsDuplicateChildren() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        var location = NellEdit(NellLocationDraft(nil))
        location.draft.name = "  "
        let repo = HealthDataRepository(context: context)
        #expect(throws: NellDraftError.self) { try repo.saveLocation(location) }
        location.draft.name = "Gym"
        var item = NellEquipmentDraft()
        item.name = "Mat"
        location.draft.equipment = [item, item]
        #expect(throws: NellDraftError.self) { try repo.saveLocation(location) }
        location.draft.equipment = [item]
        let failure = HealthDataRepository(context: context) { _ in throw NellCheckedWriteError.pendingChanges }
        #expect(throws: NellCheckedWriteError.self) { try failure.saveLocation(location) }
        #expect(!context.hasChanges)
        let fresh = ModelContext(context.container)
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutLocation>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<EquipmentItem>()) == 0)
        try repo.saveLocation(location)
        let saved = try #require(try context.fetch(FetchDescriptor<WorkoutLocation>()).first)
        #expect(saved.equipment.first?.id == item.id && saved.equipment.count == 1)
    }

    @Test func planBoundariesAndInvalidChildCannotLeaveEmptyPlan() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        var edit = NellEdit(NellPlanDraft(nil))
        edit.draft.title = " \n"
        #expect(throws: NellDraftError.self) { try repo.savePlan(edit) }
        edit.draft.title = "Plan"
        for (duration, effort) in [(5, 1), (240, 10)] {
            edit.draft.estimatedDurationMinutes = duration
            edit.draft.targetEffort = effort
            try edit.draft.validate()
        }
        for (duration, effort) in [(4, 1), (241, 1), (5, 0), (5, 11)] {
            edit.draft.estimatedDurationMinutes = duration
            edit.draft.targetEffort = effort
            #expect(throws: NellDraftError.self) { try repo.savePlan(edit) }
        }
        edit.draft.estimatedDurationMinutes = nil
        edit.draft.targetEffort = nil
        var row = NellPlanStepDraft()
        edit.draft.steps = [row]
        #expect(throws: NellDraftError.self) { try repo.savePlan(edit) }
        row.title = "Movement"
        edit.draft.steps = [row, row]
        #expect(throws: NellDraftError.self) { try repo.savePlan(edit) }
        row.weight = "nan"
        edit.draft.steps = [row]
        #expect(throws: NellDraftError.self) { try repo.savePlan(edit) }
        #expect(!context.hasChanges && edit.draft.steps[0].weight == "nan")
        let fresh = ModelContext(context.container)
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutPlan>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutStep>()) == 0)
    }

    @Test func stepLimitsAndTypeChangePreviewMatchTheAppliedValues() throws {
        var row = NellPlanStepDraft()
        row.title = "Step"
        row.instruction = "My instructions"
        row.notes = "Keep this"
        row.sets = 20
        row.reps = 100
        row.weight = "2000"
        row.sideRaw = WorkoutStepSide.left.rawValue
        row.restSeconds = 600
        #expect(try row.targets(comparedTo: nil).weight == 2000)
        for (sets, reps, rest) in [(0, 1, 1), (21, 1, 1), (1, 0, 1), (1, 101, 1), (1, 1, -1), (1, 1, 601)] {
            var invalid = row
            invalid.sets = sets
            invalid.reps = reps
            invalid.restSeconds = rest
            #expect(throws: NellDraftError.self) { try invalid.targets(comparedTo: nil) }
        }
        let change = row.changingType(to: .cardio)
        #expect(change.cleared == ["sets", "reps", "side", "weight", "rest after"])
        #expect(row.type == .exercise && row.weight == "2000")
        var cardio = change.draft
        #expect(cardio.sets == nil && cardio.reps == nil && cardio.restSeconds == nil)
        #expect(cardio.weight.isEmpty && cardio.sideRaw == WorkoutStepSide.none.rawValue)
        #expect(cardio.notes == row.notes && cardio.instruction == row.instruction)
        cardio.minutes = 180
        cardio.seconds = 59
        cardio.distance = "1000000"
        let targets = try cardio.targets(comparedTo: nil)
        #expect(targets.duration == 10_859 && targets.distance == 1_000_000)
        #expect(cardio.changingType(to: .exercise).cleared == ["duration", "distance"])
        for invalid in ["0", "-1", "NaN", "1.2.3", "1000001"] {
            cardio.distance = invalid
            #expect(throws: NellDraftError.self) { try cardio.targets(comparedTo: nil) }
        }
        cardio.distance = ""
        for (minutes, seconds) in [(-1, 0), (181, 0), (0, -1), (0, 60), (Int.max, 0)] {
            cardio.minutes = minutes
            cardio.seconds = seconds
            #expect(throws: NellDraftError.self) { try cardio.targets(comparedTo: nil) }
        }
    }
}
