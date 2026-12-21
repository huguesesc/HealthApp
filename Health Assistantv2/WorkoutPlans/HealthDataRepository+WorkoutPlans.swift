import Foundation
import SwiftData

struct WorkoutPlanStepSnapshot: Codable, Equatable {
    var order: Int
    var type: String
    var exerciseIDSnapshot: String?
    var title: String
    var instruction: String?
    var sets: Int?
    var reps: Int?
    var durationSeconds: Int?
    var distanceMeters: Double?
    var targetWeightKilograms: Double?
    var restSeconds: Int?
    var side: String?
    var equipment: String?
    var notes: String?
}

struct WorkoutPlanSnapshot: Codable, Equatable {
    var title: String
    var goal: String?
    var estimatedDurationMinutes: Int?
    var targetEffort: Int?
    var location: String?
    var equipmentSummary: String?
    var source: String
    var steps: [WorkoutPlanStepSnapshot]
}

private extension CheckedWriteRollback {
    func capturePlan(_ plan: WorkoutPlan) {
        capture(plan, \.title)
        capture(plan, \.goalText, \.notes, \.locationNameSnapshot, \.locationCategoryRawSnapshot, \.equipmentSummarySnapshot)
        capture(plan, \.estimatedDurationMinutes, \.targetEffort)
        capture(plan, \.locationIDSnapshot)
        capture(plan, \.isArchived)
        capture(plan, \.updatedAt)
        captureChildren(plan, \.steps, inverse: \WorkoutStep.plan)
        for step in plan.steps {
            capture(step, \.order)
            capture(step, \.typeRaw, \.title, \.sideRaw)
            capture(step, \.instruction, \.equipmentNameSnapshot, \.notes)
            capture(step, \.sets, \.reps, \.durationSeconds, \.restSeconds)
            capture(step, \.distanceMeters, \.targetWeightKilograms)
            capture(step, \.updatedAt)
        }
    }
}

extension HealthDataRepository {
    // MARK: Plans

    func planLocation(_ location: WorkoutLocation) -> NellPlanLocation {
        NellPlanLocation(id: location.id, name: location.name, categoryRaw: location.categoryRaw,
                         equipment: availableEquipmentNames(in: location).joined(separator: ", "))
    }

    func savePlan(_ edit: NellEdit<NellPlanDraft>) throws {
        guard edit.isDirty else { return }
        let draft = edit.draft
        try draft.validate()
        var changes: [UUID: NellPlanStepDraft.Targets] = [:]
        for row in draft.steps {
            let prior = edit.original.steps.first { $0.id == row.id }
            if prior != row { changes[row.id] = try row.targets(comparedTo: prior) }
        }
        try checkedWrite { rollback in
            let existing = try editorRecord(edit, fetch: { context -> WorkoutPlan? in
                guard let id = edit.original.id else { return nil }
                return try context.fetch(FetchDescriptor<WorkoutPlan>()).first { $0.id == id }
            }, snapshot: { NellPlanDraft($0) })

            // Never refresh an old snapshot just because its source was renamed
            // or archived. A newly selected snapshot must still match the preview.
            if draft.location != edit.original.location, draft.location != NellPlanLocation() {
                let reader = ModelContext(context.container)
                guard let selected = try reader.fetch(FetchDescriptor<WorkoutLocation>()).first(where: {
                    $0.id == draft.location.id && $0.isActive
                }), planLocation(selected) == draft.location else {
                    throw NellDraftError("This location changed. Choose a location again before saving.")
                }
            }

            let plan = existing ?? WorkoutPlan(title: draft.title.trimmed)
            if let existing { rollback.capturePlan(existing) }
            else { context.insert(plan) }
            if draft.title != edit.original.title { plan.title = draft.title.trimmed }
            plan.goalText = draft.goal.editorText(replacing: plan.goalText)
            plan.notes = draft.notes.editorText(replacing: plan.notes)
            plan.estimatedDurationMinutes = draft.estimatedDurationMinutes
            plan.targetEffort = draft.targetEffort
            plan.locationIDSnapshot = draft.location.id
            plan.locationNameSnapshot = draft.location.name
            plan.locationCategoryRawSnapshot = draft.location.categoryRaw
            plan.equipmentSummarySnapshot = draft.location.equipment
            plan.isArchived = draft.isArchived
            plan.updatedAt = .now

            if draft.steps != edit.original.steps {
                stageSteps(draft.steps, changes: changes, in: plan)
            }
        }
    }

    private func stageSteps(_ rows: [NellPlanStepDraft], changes: [UUID: NellPlanStepDraft.Targets],
                            in plan: WorkoutPlan) {
        let previous = plan.steps
        let retained = Set(rows.map(\.id))
        for step in previous where !retained.contains(step.id) {
            context.delete(step)
        }
        for (index, row) in rows.enumerated() {
            let current = previous.first { $0.id == row.id }
            let step = current ?? WorkoutStep(id: row.id, order: index, type: row.type,
                                             exerciseIDSnapshot: row.exerciseIDSnapshot, title: row.title.trimmed)
            if current == nil {
                context.insert(step)
                step.plan = plan
            }
            if step.order != index {
                step.order = index
                step.updatedAt = .now
            }
            guard let targets = changes[row.id] else { continue }
            step.typeRaw = row.typeRaw
            if row.title != step.title { step.title = row.title.trimmed }
            step.instruction = row.instruction.editorText(replacing: step.instruction)
            step.sets = row.sets
            step.reps = row.reps
            step.durationSeconds = targets.duration
            step.distanceMeters = targets.distance
            step.targetWeightKilograms = targets.weight
            step.restSeconds = row.restSeconds
            step.sideRaw = row.sideRaw
            step.equipmentNameSnapshot = row.equipment.editorText(replacing: step.equipmentNameSnapshot)
            step.notes = row.notes.editorText(replacing: step.notes)
            step.updatedAt = .now
        }
    }

    func activeWorkoutPlans() -> [WorkoutPlan] {
        allWorkoutPlans().filter { !$0.isArchived }
    }

    func allWorkoutPlans() -> [WorkoutPlan] {
        fetchWorkoutPlanModels(
            FetchDescriptor<WorkoutPlan>(
                sortBy: [SortDescriptor(\WorkoutPlan.updatedAt, order: .reverse)]
            )
        )
    }

    /// Commit the new confirmed plan, location snapshot and all steps together.
    /// No intermediate save can leave an empty plan or falsely report success.
    func addConfirmedWorkoutPlan(_ plan: WorkoutPlan, steps: [WorkoutStep],
                                 location: WorkoutLocation?) throws {
        guard !context.hasChanges else { throw NellCheckedWriteError.pendingChanges }
        plan.locationIDSnapshot = location?.id
        plan.locationNameSnapshot = location?.name
        plan.locationCategoryRawSnapshot = location?.categoryRaw
        plan.equipmentSummarySnapshot = location.map { availableEquipmentNames(in: $0).joined(separator: ", ") }
        plan.updatedAt = .now
        context.insert(plan)
        for (index, step) in steps.enumerated() {
            step.order = index
            step.plan = plan
            context.insert(step)
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func matchingActiveLocation(named name: String?) -> WorkoutLocation? {
        guard let cleaned = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cleaned.isEmpty else { return nil }
        return activeLocations().first {
            $0.name.caseInsensitiveCompare(cleaned) == .orderedSame
        }
    }

    func availableEquipmentNames(in location: WorkoutLocation) -> [String] {
        location.equipment
            .filter(\.isAvailable)
            .map(\.name)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func isEquipmentNameAvailable(_ name: String?, at location: WorkoutLocation?) -> Bool {
        guard let location,
              let cleaned = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cleaned.isEmpty else { return false }
        return location.equipment.contains {
            $0.isAvailable && (
                $0.name.caseInsensitiveCompare(cleaned) == .orderedSame
                    || $0.category.displayName.caseInsensitiveCompare(cleaned) == .orderedSame
            )
        }
    }

    // MARK: Compact snapshots

    func workoutPlanSnapshots(limit: Int = 20) -> [WorkoutPlanSnapshot] {
        Array(activeWorkoutPlans().prefix(max(limit, 0))).map { plan in
            WorkoutPlanSnapshot(
                title: plan.title,
                goal: plan.goalText,
                estimatedDurationMinutes: plan.estimatedDurationMinutes,
                targetEffort: plan.targetEffort,
                location: plan.locationNameSnapshot,
                equipmentSummary: plan.equipmentSummarySnapshot,
                source: plan.source.displayName,
                steps: plan.orderedSteps.map {
                    WorkoutPlanStepSnapshot(
                        order: $0.order,
                        type: $0.type.displayName,
                        exerciseIDSnapshot: $0.exerciseIDSnapshot,
                        title: $0.title,
                        instruction: $0.instruction,
                        sets: $0.sets,
                        reps: $0.reps,
                        durationSeconds: $0.durationSeconds,
                        distanceMeters: $0.distanceMeters,
                        targetWeightKilograms: $0.targetWeightKilograms,
                        restSeconds: $0.restSeconds,
                        side: $0.side == .none ? nil : $0.side.displayName,
                        equipment: $0.equipmentNameSnapshot,
                        notes: $0.notes
                    )
                }
            )
        }
    }

    // MARK: Helpers

    private func fetchWorkoutPlanModels<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) -> [T] {
        (try? context.fetch(descriptor)) ?? []
    }
}
