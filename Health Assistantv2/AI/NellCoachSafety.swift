import Foundation

enum NellCheckedWriteError: Error { case pendingChanges }

/// Explicit capabilities, never infer authority from a model-supplied name.
/// The transport and execution loop share the same allowlist.
enum NellCoachToolPolicy {
    static func allows(_ name: String, savedContext: Bool) -> Bool {
        allows(name, groups: savedContext ? NellAIConsent.legacyGroups : [])
    }

    static func allows(_ name: String, groups: Set<NellAIContextGroup>) -> Bool {
        switch name {
        case "propose_meal", "propose_workout": return true
        case "get_recent_summaries": return groups.contains(.summaries)
        case "get_health_profile": return groups.contains(.profile)
        case "get_workout_locations": return groups.contains(.environments)
        case "get_workout_plans": return groups.contains(.programmes)
        case "get_exercise_candidates", "propose_workout_plan":
            // Candidate selection can use both saved profile defaults and local inventory.
            return groups.contains(.profile) && groups.contains(.environments)
        default: return false
        }
    }

    static func validInput(name: String, data: Data) -> Bool {
        guard allows(name, savedContext: true), data.count <= 16_384,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        let fields = Set(object.keys)
        switch name {
        case "get_health_profile", "get_workout_locations", "get_workout_plans":
            return fields.isEmpty
        case "get_recent_summaries":
            return fields.isSubset(of: ["days"])
        case "get_exercise_candidates":
            return fields.isSubset(of: ["location", "goal", "duration_minutes"])
        case "propose_meal":
            return fields.isSubset(of: ["description", "items", "calories", "protein_g", "carbs_g", "fat_g", "confidence"])
        case "propose_workout":
            return fields.isSubset(of: ["type", "perceived_effort", "duration_minutes", "sets"])
        case "propose_workout_plan":
            return fields.isSubset(of: ["title", "goal", "estimated_duration_minutes", "target_effort", "location", "notes", "steps"])
        default:
            return false
        }
    }
}

/// Operational data-quality bounds, NOT medical limits or clinical guidance.
/// Historical measurements are kept distinct from recommended training.
enum NellCoachProposalValidation {
    private static func text(_ value: String?, max: Int, required: Bool = false) -> Bool {
        guard let value else { return !required }
        return value.utf8.count <= max && (!required || !value.trimmed.isEmpty)
    }

    private static func integer(_ value: Int?, _ range: ClosedRange<Int>) -> Bool {
        value.map(range.contains) ?? true
    }

    private static func decimal(_ value: Double?, _ range: ClosedRange<Double>) -> Bool {
        value.map { $0.isFinite && range.contains($0) } ?? true
    }

    static func meal(_ draft: MealProposal) -> Bool {
        guard text(draft.description, max: 2_000, required: true),
              NellMealRepeatDraft.validNutrition(calories: draft.calories,
                  grams: [draft.proteinGrams, draft.carbsGrams, draft.fatGrams]),
              draft.confidence.map({ ["low", "medium", "high"].contains($0) }) ?? true,
              (draft.items?.count ?? 0) <= 100 else { return false }
        return (draft.items ?? []).allSatisfy {
            text($0.food, max: 300, required: true) &&
            text($0.quantity, max: 200) &&
            decimal($0.grams, 0...1_000_000) &&
            NellMealRepeatDraft.validNutrition(calories: $0.calories,
                grams: [$0.proteinGrams, $0.carbsGrams, $0.fatGrams])
        }
    }

    static func workout(_ draft: WorkoutProposal) -> Bool {
        guard text(draft.type, max: 200, required: true),
              integer(draft.durationMinutes, 1...1_440),
              integer(draft.perceivedEffort, 1...10),
              (draft.sets?.count ?? 0) <= 200 else { return false }
        return (draft.sets ?? []).allSatisfy {
            text($0.exercise, max: 200, required: true) &&
            (1...10_000).contains($0.reps) &&
            decimal($0.weightKilograms, 0...2_000)
        }
    }

    static func plan(_ draft: WorkoutPlanProposal) -> Bool {
        guard text(draft.title, max: 200, required: true),
              text(draft.goal, max: 1_000),
              text(draft.location, max: 200),
              text(draft.notes, max: 2_000),
              integer(draft.estimatedDurationMinutes, 5...240),
              integer(draft.targetEffort, 1...10),
              (1...100).contains(draft.steps.count) else { return false }
        return draft.steps.allSatisfy {
            WorkoutStepType(rawValue: $0.type) != nil &&
            ($0.side.map { WorkoutStepSide(rawValue: $0) != nil } ?? true) &&
            text($0.title, max: 200, required: true) &&
            text($0.exerciseID, max: 200) &&
            text($0.instruction, max: 2_000) &&
            text($0.equipment, max: 200) &&
            text($0.notes, max: 2_000) &&
            integer($0.sets, 1...100) &&
            integer($0.reps, 1...1_000) &&
            integer($0.durationSeconds, 1...86_400) &&
            decimal($0.distanceMeters, 0.0001...1_000_000) &&
            decimal($0.targetWeightKilograms, 0...2_000) &&
            integer($0.restSeconds, 0...3_600)
        }
    }
}
