import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellExplicitSaveTests {
    private enum Failure: Error { case injected }

    private func failing(_ context: ModelContext) -> HealthDataRepository {
        HealthDataRepository(context: context) { staged in
            #expect(staged.hasChanges)
            throw Failure.injected
        }
    }

    @Test func revertingChangesLeavesEveryEditorCleanAndSkipsTheSave() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let home = WorkoutLocation(name: "Home")
        let plan = WorkoutPlan(title: "Plan")
        try repo.addLocation(home)
        try repo.addWorkoutPlan(plan)
        let profile = try repo.currentProfile()
        let dates = [profile.updatedAt, home.updatedAt, plan.updatedAt]

        var coaching = NellEdit(NellProfileDraft(profile))
        var location = NellEdit(NellLocationDraft(home))
        var programme = NellEdit(NellPlanDraft(plan))
        coaching.draft.weeklyTrainingDays = 1
        location.draft.isActive = false
        programme.draft.location = repo.planLocation(home)
        #expect(coaching.isDirty && location.isDirty && programme.isDirty)
        coaching.draft.weeklyTrainingDays = nil
        location.draft.isActive = true
        programme.draft.location = programme.original.location
        #expect(!coaching.isDirty && !location.isDirty && !programme.isDirty)
        let writer = failing(context)
        try writer.saveProfile(coaching)
        try writer.saveLocation(location)
        try writer.savePlan(programme)
        #expect(!context.hasChanges)
        #expect([profile.updatedAt, home.updatedAt, plan.updatedAt] == dates)
    }

    @Test func openingAndDiscardingProfileNeverCreatesOrUpdatesARecord() throws {
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let repo = HealthDataRepository(context: context)
        var edit = NellEdit(NellProfileDraft(try repo.existingProfileChecked()))
        edit.draft.notes = "Draft only"
        #expect(edit.isDirty && !context.hasChanges)
        #expect(try repo.existingProfileChecked() == nil)
        #expect(throws: Failure.self) { try failing(context).saveProfile(edit) }
        #expect(try repo.existingProfileChecked() == nil)
        #expect(edit.draft.notes == "Draft only")
        try repo.saveProfile(edit)
        let profile = try #require(try repo.existingProfileChecked())
        let before = profile.updatedAt
        edit = NellEdit(NellProfileDraft(profile))
        edit.draft.notes = "Never saved"
        edit.draft.weeklyTrainingDays = 4
        try repo.addCheckInChecked(DailyCheckIn(energy: 3))
        edit = NellEdit(edit.original)
        #expect(!edit.isDirty && !context.hasChanges)
        #expect(profile.updatedAt == before && profile.notes == "Draft only")
        let reader = HealthDataRepository(context: ModelContext(context.container))
        let stored = try #require(try reader.existingProfileChecked())
        #expect(stored.notes == "Draft only" && stored.weeklyTrainingDays == nil)
    }

    @Test func profileFailureKeepsDraftAndRetryPreservesOtherProfileFields() throws {
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let profile = HealthProfile(primaryGoal: .custom)
        profile.goalDetail = "  Keep verbatim  "
        context.insert(profile)
        try context.save()
        var edit = NellEdit(NellProfileDraft(profile))
        edit.draft.generalPreferences = "Morning"
        profile.birthYear = 1995
        profile.sharePersonalHealthContext = true
        try context.save()
        let before = profile.updatedAt
        #expect(throws: Failure.self) { try failing(context).saveProfile(edit) }
        #expect(!context.hasChanges && profile.updatedAt == before && profile.generalPreferences == nil)
        #expect(edit.isDirty && edit.draft.generalPreferences == "Morning")
        try HealthDataRepository(context: context).saveProfile(edit)
        let reader = HealthDataRepository(context: ModelContext(context.container))
        let saved = try #require(try reader.existingProfileChecked())
        #expect(saved.generalPreferences == "Morning" && saved.goalDetail == "  Keep verbatim  ")
        #expect(saved.sharePersonalHealthContext == true && saved.birthYear == 1995)
        #expect(saved.weeklyTrainingDays == nil && saved.preferredSessionMinutes == nil)
    }

    @Test func personalHealthFailurePreservesDraftAndPrivateSharingChoice() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let profile = try repo.currentProfile()
        let original = NellPersonalHealthDraft(profile: profile)
        var draft = original
        draft.birthYearText = "1995"
        draft.shareWithCoach = true
        #expect(throws: Failure.self) {
            try failing(context).savePersonalHealth(draft, original: original)
        }
        #expect(!context.hasChanges && profile.sharePersonalHealthContext == nil && profile.birthYear == nil)
        #expect(draft.birthYearText == "1995" && draft.shareWithCoach)
        try repo.savePersonalHealth(draft, original: original)
        let reader = HealthDataRepository(context: ModelContext(context.container))
        let saved = try #require(try reader.existingProfileChecked())
        #expect(saved.birthYear == 1995 && saved.sharePersonalHealthContext == true)
        #expect(saved.cycleTrackingEnabled == nil && saved.sexForHealthRaw == nil)
    }

    @Test func locationChangesStayTogetherIncludingArchiveAndChildRemoval() throws {
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let repo = HealthDataRepository(context: context)
        let home = WorkoutLocation(name: "Home")
        context.insert(home)
        let mat = EquipmentItem(name: "Mat", location: home)
        let load = EquipmentItem(name: "Weight", minWeightKilograms: 2.125, location: home)
        context.insert(mat)
        context.insert(load)
        try context.save()
        var edit = NellEdit(NellLocationDraft(home))
        edit.draft.name = "Studio"
        edit.draft.isActive = false
        edit.draft.equipment.removeAll { $0.id == mat.id }
        edit.draft.equipment[0].isAvailable = false
        var band = NellEquipmentDraft()
        band.name = "Band"
        edit.draft.equipment.append(band)
        #expect(!context.hasChanges && home.isActive && home.equipment.count == 2 && load.isAvailable)
        #expect(throws: Failure.self) { try failing(context).saveLocation(edit) }
        #expect(!context.hasChanges && NellLocationDraft(home) == edit.original)
        #expect(mat.location === home && load.location === home)
        #expect(home.equipment.contains { $0 === mat } && home.equipment.contains { $0 === load })
        #expect(load.isAvailable && load.minWeightKilograms == 2.125)
        let reader = ModelContext(context.container)
        let unchanged = try #require(try reader.fetch(FetchDescriptor<WorkoutLocation>()).first)
        #expect(NellLocationDraft(unchanged) == edit.original)
        #expect(edit.draft.name == "Studio" && edit.draft.equipment.last?.id == band.id)
        try repo.saveLocation(edit)
        let fresh = ModelContext(context.container)
        let saved = try #require(try fresh.fetch(FetchDescriptor<WorkoutLocation>()).first)
        #expect(!saved.isActive && saved.name == "Studio")
        #expect(Set(saved.equipment.map(\.id)) == Set([load.id, band.id]))
        #expect(try fresh.fetchCount(FetchDescriptor<EquipmentItem>()) == 2)
        let retained = try #require(saved.equipment.first { $0.id == load.id })
        #expect(!retained.isAvailable && retained.minWeightKilograms == 2.125)
        var restore = NellEdit(NellLocationDraft(home))
        restore.draft.isActive = true
        #expect(!home.isActive)
        try repo.saveLocation(restore)
        #expect(home.isActive)
    }

    @Test func newPlanSavesOnceWithReviewedEquipmentAndNoPartialRowsOnFailure() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let home = WorkoutLocation(name: "Home")
        try repo.addLocation(home)
        try repo.addEquipment(EquipmentItem(name: "Mat"), to: home)
        try repo.addEquipment(EquipmentItem(name: "Bike", isAvailable: false), to: home)
        var edit = NellEdit(NellPlanDraft(nil))
        edit.draft.title = " Strength "
        edit.draft.location = repo.planLocation(home)
        var step = NellPlanStepDraft()
        step.title = "Custom reach"
        step.weight = "2,75"
        edit.draft.steps.append(step)
        #expect(!context.hasChanges)
        #expect(throws: Failure.self) { try failing(context).savePlan(edit) }
        let reader = ModelContext(context.container)
        #expect(try reader.fetchCount(FetchDescriptor<WorkoutPlan>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<WorkoutStep>()) == 0)
        #expect(!context.hasChanges && edit.draft.steps.first?.weight == "2,75")
        var saves = 0
        let writer = HealthDataRepository(context: context) { staged in
            saves += 1
            let plan = try #require(try staged.fetch(FetchDescriptor<WorkoutPlan>()).first)
            #expect(plan.locationIDSnapshot == home.id && plan.equipmentSummarySnapshot == "Mat")
            #expect(plan.steps.count == 1)
        }
        try writer.savePlan(edit)
        #expect(saves == 1)
        let fresh = ModelContext(context.container)
        let stored = try #require(try fresh.fetch(FetchDescriptor<WorkoutPlan>()).first)
        #expect(stored.title == "Strength" && stored.locationNameSnapshot == "Home")
        #expect(stored.locationCategoryRawSnapshot == home.categoryRaw && stored.equipmentSummarySnapshot == "Mat")
        #expect(stored.steps.first?.id == step.id && stored.steps.first?.targetWeightKilograms == 2.75)
        #expect(stored.estimatedDurationMinutes == nil && stored.targetEffort == nil)
    }

    @Test func failedReorderRestoresGraphAndRetryNeverChangesExecution() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let plan = WorkoutPlan(title: "Earlier", locationNameSnapshot: "Original gym", source: .assistant)
        let custom = WorkoutStep(order: 0, type: .exercise, exerciseIDSnapshot: "future.custom",
                                 title: "Free movement", instruction: "  Keep my cue.  ", notes: "Private")
        let rest = WorkoutStep(order: 1, type: .rest, title: "Pause", durationSeconds: 30)
        let last = WorkoutStep(order: 2, type: .freeform, title: "Walk")
        try repo.addWorkoutPlan(plan)
        for step in [custom, rest, last] { try repo.addWorkoutStep(step, to: plan) }
        let execution = try #require(try repo.startActiveWorkout(from: plan))
        let originalIDs = plan.orderedSteps.map(\.id)
        var edit = NellEdit(NellPlanDraft(plan))
        edit.draft.steps.swapAt(0, 2)
        edit.draft.steps.remove(at: 1)
        edit.draft.steps[1].title = "New name"
        edit.draft.title = "Updated"
        edit.draft.isArchived = true
        edit.draft.location = NellPlanLocation()
        #expect(plan.orderedSteps.map(\.id) == originalIDs && !context.hasChanges)
        #expect(throws: Failure.self) { try failing(context).savePlan(edit) }
        #expect(!context.hasChanges && NellPlanDraft(plan) == edit.original)
        #expect(rest.plan === plan && plan.steps.contains { $0 === rest })
        #expect(custom.order == 0 && last.order == 2 && custom.title == "Free movement")
        #expect(edit.draft.steps.map(\.id) == [last.id, custom.id])
        let reader = ModelContext(context.container)
        let unchanged = try #require(try reader.fetch(FetchDescriptor<WorkoutPlan>()).first)
        #expect(NellPlanDraft(unchanged) == edit.original)
        try repo.savePlan(edit)
        let fresh = ModelContext(context.container)
        let saved = try #require(try fresh.fetch(FetchDescriptor<WorkoutPlan>()).first)
        #expect(saved.isArchived && saved.source == .assistant && saved.locationNameSnapshot == nil)
        #expect(saved.orderedSteps.map(\.order) == [0, 1])
        #expect(saved.orderedSteps.map(\.id) == [last.id, custom.id])
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutStep>()) == 2)
        let retained = try #require(saved.orderedSteps.last)
        #expect(retained.persistentModelID == custom.persistentModelID)
        #expect(retained.title == "New name" && retained.exerciseIDSnapshot == "future.custom")
        #expect(retained.instruction == "  Keep my cue.  " && retained.notes == "Private")
        #expect(retained.sets == nil && retained.reps == nil && retained.restSeconds == nil)
        let active = try #require(try fresh.fetch(FetchDescriptor<ActiveWorkoutSession>()).first)
        #expect(active.id == execution.id && active.titleSnapshot == "Earlier")
        #expect(active.locationNameSnapshot == "Original gym")
        #expect(active.orderedSteps.map(\.title) == ["Free movement", "Pause", "Walk"])
        #expect(active.orderedSteps.compactMap(\.sourcePlanStepIDSnapshot) == originalIDs)
        #expect(active.orderedSteps.first?.instruction == "  Keep my cue.  ")
    }

    @Test func unrelatedPendingChangesAreNeitherSavedNorRolledBack() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        var profile = NellEdit(NellProfileDraft(nil))
        profile.draft.notes = "Draft"
        var location = NellEdit(NellLocationDraft(nil))
        location.draft.name = "Draft"
        var plan = NellEdit(NellPlanDraft(nil))
        plan.draft.title = "Draft"
        let pending = DailyCheckIn(energy: 2)
        context.insert(pending)
        #expect(throws: NellCheckedWriteError.self) { try repo.saveProfile(profile) }
        #expect(throws: NellCheckedWriteError.self) { try repo.saveLocation(location) }
        #expect(throws: NellCheckedWriteError.self) { try repo.savePlan(plan) }
        #expect(context.hasChanges && pending.modelContext === context)
        let fresh = ModelContext(context.container)
        #expect(try fresh.fetchCount(FetchDescriptor<DailyCheckIn>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<HealthProfile>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutLocation>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<WorkoutPlan>()) == 0)
    }

    @Test func staleEditorsCannotOverwriteNewerChangesOrResurrectDeletedRecords() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let profile = try repo.currentProfile()
        var edit = NellEdit(NellProfileDraft(profile))
        edit.draft.notes = "Open draft"
        let other = ModelContext(context.container)
        let changed = try #require(try other.fetch(FetchDescriptor<HealthProfile>()).first)
        changed.notes = "Later edit"
        try other.save()
        #expect(throws: NellDraftError.self) { try repo.saveProfile(edit) }
        #expect(edit.draft.notes == "Open draft" && !context.hasChanges)
        let home = WorkoutLocation(name: "Home")
        try repo.addLocation(home)
        var location = NellEdit(NellLocationDraft(home))
        location.draft.name = "New name"
        var plan = NellEdit(NellPlanDraft(nil))
        plan.draft.title = "Plan"
        plan.draft.location = repo.planLocation(home)
        home.isActive = false
        try context.save()
        #expect(throws: NellDraftError.self) { try repo.saveLocation(location) }
        #expect(throws: NellDraftError.self) { try repo.savePlan(plan) }
        context.delete(home)
        try context.save()
        #expect(throws: NellDraftError.self) { try repo.saveLocation(location) }
        #expect(try context.fetchCount(FetchDescriptor<WorkoutLocation>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutPlan>()) == 0)
    }

    @Test func discardedNestedDraftsAndUnrelatedSaveLeaveParentsUntouched() throws {
        let context = ModelContext(PersistenceController(inMemory: true).container)
        let repo = HealthDataRepository(context: context)
        let home = WorkoutLocation(name: "Home")
        try repo.addLocation(home)
        try repo.addEquipment(EquipmentItem(name: "Mat"), to: home)
        let plan = WorkoutPlan(title: "Stored", locationIDSnapshot: home.id, locationNameSnapshot: "Old name")
        try repo.addWorkoutPlan(plan)
        try repo.addWorkoutStep(WorkoutStep(order: 0, type: .exercise, title: "Press"), to: plan)
        var location = NellEdit(NellLocationDraft(home))
        var programme = NellEdit(NellPlanDraft(plan))
        var child = NellEdit(location.draft.equipment[0])
        child.draft.name = "Unsaved"
        var step = NellEdit(programme.draft.steps[0])
        step.draft.title = "Unsaved"
        #expect(child.isDirty && step.isDirty && !location.isDirty && !programme.isDirty)
        location.draft.equipment[0] = child.draft
        programme.draft.steps[0] = step.draft
        programme.draft.location = NellPlanLocation()
        #expect(location.isDirty && programme.isDirty && !context.hasChanges)
        try repo.addCheckInChecked(DailyCheckIn(energy: 4))
        let fresh = ModelContext(context.container)
        let savedHome = try #require(try fresh.fetch(FetchDescriptor<WorkoutLocation>()).first)
        let savedPlan = try #require(try fresh.fetch(FetchDescriptor<WorkoutPlan>()).first)
        #expect(NellLocationDraft(savedHome) == location.original)
        #expect(NellPlanDraft(savedPlan) == programme.original)
        var rename = NellEdit(programme.original)
        rename.draft.title = "Renamed"
        try repo.savePlan(rename)
        #expect(plan.locationNameSnapshot == "Old name" && plan.locationIDSnapshot == home.id)
    }
}
