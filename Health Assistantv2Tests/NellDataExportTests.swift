import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellDataExportTests {
    private func sections(_ data: Data) throws -> [String: Any] {
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["format"] as? String == "nell.personal-data-export")
        #expect(root["version"] as? Int == 1)
        return try #require(root["sections"] as? [String: Any])
    }

    @Test func explicitGroupsKeepCycleAndProfileOutOfNutritionExport() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let meal = Meal(rawText: "Synthetic lunch")
        meal.calories = 450
        context.insert(meal)
        let profile = HealthProfile()
        profile.birthDateKey = "1995-02-01"
        context.insert(profile)
        try context.save()
        let data = try NellDataExport.make(groups: [.nutrition], context: context)
        let groups = try sections(data)
        #expect(Set(groups.keys) == ["nutrition"])
        let nutrition = try #require(groups["nutrition"] as? [String: Any])
        let meals = try #require(nutrition["meals"] as? [[String: Any]])
        #expect(meals.count == 1)
        #expect(meals.first?["rawText"] as? String == "Synthetic lunch")
        #expect(meals.first?["calories"] as? Int == 450)
        #expect(meals.first?["proteinGrams"] is NSNull)
        #expect(!String(decoding: data, as: UTF8.self).contains("1995-02-01"))
    }

    @Test func workoutSetsLinkToCorrectSessionWithoutGuessing() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let first = WorkoutSession(type: "Strength", sets: [
            ExerciseSet(exerciseName: "Goblet squat", reps: 10, weightKilograms: 14)
        ])
        let second = WorkoutSession(type: "Mobility", sets: [
            ExerciseSet(exerciseName: "Reach", reps: 6)
        ])
        context.insert(first)
        context.insert(second)
        try context.save()
        let groups = try sections(NellDataExport.make(groups: [.training], context: context))
        let training = try #require(groups["training"] as? [String: Any])
        let workouts = try #require(training["workoutSessions"] as? [[String: Any]])
        let sets = try #require(training["exerciseSets"] as? [[String: Any]])
        #expect(workouts.count == 2)
        #expect(sets.count == 2)
        let strength = try #require(workouts.first(where: { $0["type"] as? String == "Strength" })?["exportID"] as? String)
        let squat = try #require(sets.first(where: { $0["exerciseName"] as? String == "Goblet squat" }))
        #expect(squat["sessionExportID"] as? String == strength)
        #expect(squat["weightKilograms"] as? Double == 14)
    }

    @Test func allGroupsCoverEverySchemaEntityAndEmptySelectionFails() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        #expect(throws: NellDataExportError.self) {
            try NellDataExport.make(groups: [], context: context)
        }
        let data = try NellDataExport.make(groups: Set(NellExportGroup.allCases), context: context)
        let groups = try sections(data)
        let entityCount = groups.values.compactMap { $0 as? [String: Any] }.reduce(0) { $0 + $1.count }
        #expect(entityCount == HealthAppSchemaV4.models.count)
        #expect(groups.count == NellExportGroup.allCases.count)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["recordCount"] as? Int == 0)
    }
}
