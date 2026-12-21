import SwiftData
@testable import Health_Assistantv2

// Seed existing records for tests. Production editors only accept value drafts.
extension HealthDataRepository {
    func addLocation(_ location: WorkoutLocation) throws {
        try checkedWrite { _ in context.insert(location) }
    }

    func addEquipment(_ item: EquipmentItem, to location: WorkoutLocation) throws {
        try checkedWrite { rollback in
            rollback.captureChildren(location, \.equipment, inverse: \EquipmentItem.location)
            context.insert(item)
            item.location = location
        }
    }

    func addWorkoutPlan(_ plan: WorkoutPlan) throws {
        try checkedWrite { _ in context.insert(plan) }
    }

    func addWorkoutStep(_ step: WorkoutStep, to plan: WorkoutPlan) throws {
        try checkedWrite { rollback in
            rollback.captureChildren(plan, \.steps, inverse: \WorkoutStep.plan)
            step.order = plan.steps.count
            context.insert(step)
            step.plan = plan
        }
    }
}
