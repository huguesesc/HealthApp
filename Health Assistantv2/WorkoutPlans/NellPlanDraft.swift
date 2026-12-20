import Foundation

struct NellPlanLocation: Equatable, Sendable {
    var id: UUID?
    var name: String?
    var categoryRaw: String?
    var equipment: String?
}

struct NellPlanDraft: Equatable, Sendable {
    let id: UUID?
    var title: String
    var goal: String
    var notes: String
    var estimatedDurationMinutes: Int?
    var targetEffort: Int?
    var location: NellPlanLocation
    var isArchived: Bool
    var steps: [NellPlanStepDraft]

    @MainActor init(_ plan: WorkoutPlan?) {
        id = plan?.id
        title = plan?.title ?? ""
        goal = plan?.goalText ?? ""
        notes = plan?.notes ?? ""
        estimatedDurationMinutes = plan?.estimatedDurationMinutes
        targetEffort = plan?.targetEffort
        location = NellPlanLocation(id: plan?.locationIDSnapshot, name: plan?.locationNameSnapshot,
                                    categoryRaw: plan?.locationCategoryRawSnapshot,
                                    equipment: plan?.equipmentSummarySnapshot)
        isArchived = plan?.isArchived ?? false
        steps = (plan?.orderedSteps ?? []).map { NellPlanStepDraft($0) }
    }

    func validate() throws {
        guard !title.trimmed.isEmpty else { throw NellDraftError("Enter a plan title.") }
        guard estimatedDurationMinutes.map({ (5...240).contains($0) }) ?? true,
              targetEffort.map({ (1...10).contains($0) }) ?? true else {
            throw NellDraftError("Choose 5–240 minutes and effort from 1 to 10, or leave them unset.")
        }
        guard Set(steps.map(\.id)).count == steps.count else {
            throw NellDraftError("Review the duplicate steps.")
        }
    }
}

struct NellPlanStepDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    let exerciseIDSnapshot: String?
    private(set) var typeRaw: String
    var title: String
    var instruction: String
    var sets: Int?
    var reps: Int?
    var minutes: Int
    var seconds: Int
    var distance: String
    var weight: String
    var restSeconds: Int?
    var sideRaw: String
    var equipment: String
    var notes: String

    @MainActor init(_ step: WorkoutStep? = nil) {
        id = step?.id ?? UUID()
        exerciseIDSnapshot = step?.exerciseIDSnapshot
        typeRaw = step?.typeRaw ?? WorkoutStepType.exercise.rawValue
        title = step?.title ?? ""
        instruction = step?.instruction ?? ""
        sets = step?.sets
        reps = step?.reps
        minutes = (step?.durationSeconds ?? 0) / 60
        seconds = (step?.durationSeconds ?? 0) % 60
        distance = step?.distanceMeters.map { String($0) } ?? ""
        weight = step?.targetWeightKilograms.map { String($0) } ?? ""
        restSeconds = step?.restSeconds
        sideRaw = step?.sideRaw ?? WorkoutStepSide.none.rawValue
        equipment = step?.equipmentNameSnapshot ?? ""
        notes = step?.notes ?? ""
    }

    var type: WorkoutStepType { WorkoutStepType(rawValue: typeRaw) ?? .freeform }

    /// Preview and apply the same transformation, so the warning always lists
    /// exactly the values that the new movement type will remove.
    func changingType(to next: WorkoutStepType) -> (draft: Self, cleared: [String]) {
        var result = self
        var cleared: [String] = []
        guard next.rawValue != typeRaw else { return (self, []) }
        result.typeRaw = next.rawValue
        if !next.supportsSets, sets != nil {
            result.sets = nil
            cleared.append("sets")
        }
        if !next.supportsReps, reps != nil {
            result.reps = nil
            cleared.append("reps")
        }
        if !next.supportsSets && !next.supportsReps, sideRaw != WorkoutStepSide.none.rawValue {
            result.sideRaw = WorkoutStepSide.none.rawValue
            cleared.append("side")
        }
        if !next.supportsDuration, minutes != 0 || seconds != 0 {
            result.minutes = 0
            result.seconds = 0
            cleared.append("duration")
        }
        if !next.supportsDistance, !distance.isEmpty {
            result.distance = ""
            cleared.append("distance")
        }
        if !next.supportsLoad, !weight.isEmpty {
            result.weight = ""
            cleared.append("weight")
        }
        if !next.supportsRestAfter, restSeconds != nil {
            result.restSeconds = nil
            cleared.append("rest after")
        }
        return (result, cleared)
    }

    typealias Targets = (duration: Int?, distance: Double?, weight: Double?)

    func targets(comparedTo original: Self?) throws -> Targets {
        guard !title.trimmed.isEmpty else { throw NellDraftError("Enter a step title.") }
        guard WorkoutStepType(rawValue: typeRaw) != nil, WorkoutStepSide(rawValue: sideRaw) != nil else {
            throw NellDraftError("Review the step type and side.")
        }
        // Saved programmes can have targets beyond the manual controls.
        // Leave those targets intact when editing other fields.
        guard sets == original?.sets || (sets.map({ (1...20).contains($0) }) ?? true),
              reps == original?.reps || (reps.map({ (1...100).contains($0) }) ?? true),
              restSeconds == original?.restSeconds || (restSeconds.map({ (0...600).contains($0) }) ?? true) else {
            throw NellDraftError("Review sets (1–20), reps (1–100) and rest (0–600 seconds).")
        }
        guard (0...180).contains(minutes) || minutes == original?.minutes,
              (0...59).contains(seconds), minutes >= 0, minutes <= (Int.max - seconds) / 60 else {
            throw NellDraftError("Use 0–180 minutes and 0–59 seconds.")
        }
        let total = minutes * 60 + seconds
        let meters = try NellDraftNumber.decimal(distance, field: "distance")
        let kg = try NellDraftNumber.decimal(weight, field: "target weight")
        if let meters, !(0.0001...1_000_000).contains(meters) {
            throw NellDraftError("Enter a distance from 0.0001 to 1,000,000 meters or leave it blank.")
        }
        if let kg, kg > 2_000 {
            throw NellDraftError("Enter a target weight from 0 to 2000 kg or leave it blank.")
        }
        return (total == 0 ? nil : total, meters, kg)
    }
}
