import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellCoachSafetyTests {
    @Test func toolCapabilitiesDenyUnknownToolsAndUnauthorizedContext() {
        #expect(NellCoachToolPolicy.allows("propose_meal", savedContext: false))
        #expect(NellCoachToolPolicy.allows("propose_workout", savedContext: false))
        for tool in ["get_health_profile", "get_recent_summaries", "get_workout_locations",
                     "get_exercise_candidates", "get_workout_plans", "propose_workout_plan",
                     "delete_records", "send_credentials", "ignore_permissions"] {
            #expect(!NellCoachToolPolicy.allows(tool, savedContext: false))
        }
        #expect(!NellCoachToolPolicy.allows("delete_records", savedContext: true))
        #expect(!NellCoachToolPolicy.validInput(name: "get_health_profile", data: Data("{\"send_to\":\"other-provider\"}".utf8)))
        #expect(!NellCoachToolPolicy.validInput(name: "get_recent_summaries", data: Data("[]".utf8)))
        #expect(NellCoachToolPolicy.validInput(name: "get_health_profile", data: Data("{}".utf8)))
    }

    @Test func malformedAndOutOfBoundsLogsNeverReachProposalCards() async throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let engine = ChatEngine(modelContext: context)
        let cases: [(String, String)] = [
            ("propose_workout", "{\"type\":\"Run\",\"duration_minutes\":-8}"),
            ("propose_workout", "{\"type\":\"Strength\",\"sets\":[{\"exercise\":\"Squat\",\"reps\":-1}]}"),
            ("propose_meal", "{\"description\":\"Meal\",\"calories\":-1}"),
            ("propose_meal", "{\"description\":\"Meal\",\"items\":[{\"food\":\"Rice\",\"grams\":-50}]}"),
            ("propose_meal", "{\"description\":\"Meal\",\"commit\":true}"),
            ("get_recent_summaries", "{\"days\":\"all\"}"),
            ("get_recent_summaries", "{\"days\":999999}"),
            ("delete_records", "{}")
        ]
        for (index, fixture) in cases.enumerated() {
            let response = await engine.execute(.init(id: "fixture-\(index)", name: fixture.0, inputJSON: fixture.1))
            #expect(response.hasPrefix("Error:"))
        }
        #expect(engine.items.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<Meal>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
    }

    @Test func validWorkoutDraftOnlyPersistsOnExplicitConfirmationAndOnlyOnce() async throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let engine = ChatEngine(modelContext: context)
        let response = await engine.execute(.init(id: "fixture", name: "propose_workout",
            inputJSON: "{\"type\":\"Strength\",\"duration_minutes\":30,\"sets\":[{\"exercise\":\"Squat\",\"reps\":8,\"weight_kg\":14}]}"))
        #expect(response.contains("NOT saved yet"))
        #expect(try context.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
        let cards = engine.items.compactMap { item -> ChatProposal? in
            if case .proposal(let card) = item { return card }
            return nil
        }
        let card = try #require(cards.first)
        engine.confirm(card)
        engine.confirm(card)
        #expect(card.status == .saved)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutSession>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ActivityEvent>()) == 1)
    }

    @Test func pendingContextCannotFalselyMarkWorkoutSaved() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let engine = ChatEngine(modelContext: context)
        context.insert(Meal(rawText: "Unrelated unsaved draft"))
        let card = ChatProposal(kind: .workout(.init(type: "Synthetic workout",
            perceivedEffort: nil, durationMinutes: 30, sets: [])))
        engine.confirm(card)
        #expect(card.status == .pending)
        #expect(engine.errorMessage != nil)
        #expect(context.hasChanges)
        context.rollback()
        #expect(try context.fetchCount(FetchDescriptor<WorkoutSession>()) == 0)
    }

    @Test func nonFiniteAndOversizedMeasurementsAreRejected() {
        let draft = WorkoutProposal(type: "Synthetic", perceivedEffort: 5, durationMinutes: 30,
            sets: [.init(exercise: "Squat", reps: 8, weightKilograms: .infinity)])
        #expect(!NellCoachProposalValidation.workout(draft))
        let meal = MealProposal(description: "Synthetic", items: nil, calories: 100,
            proteinGrams: .nan, carbsGrams: nil, fatGrams: nil, confidence: "medium")
        #expect(!NellCoachProposalValidation.meal(meal))
    }
}
