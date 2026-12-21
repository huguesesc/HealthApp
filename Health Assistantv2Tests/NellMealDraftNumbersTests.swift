import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellMealDraftNumbersTests {
    @Test func blanksRemainUnknownAndZeroIsRecorded() throws {
        let draft = try NellMealDraftNumbers(calories: " ", protein: "0", carbs: "", fat: "")
        #expect(draft.calories == nil)
        #expect(draft.protein == 0)
        #expect(draft.carbs == nil)
        #expect(draft.fat == nil)
    }

    @Test func decimalCommaAndPointAreSupported() throws {
        let draft = try NellMealDraftNumbers(calories: "297", protein: "17,6", carbs: "27.7", fat: "11,5")
        #expect(draft.calories == 297)
        #expect(draft.protein == 17.6)
        #expect(draft.carbs == 27.7)
        #expect(draft.fat == 11.5)
    }

    @Test func invalidCalorieInputsFail() {
        for invalid in ["-1", "1.5", "abc", "1000001", "999999999999999999999999"] {
            #expect(throws: NellMealDraftNumberError.invalidCalories) {
                try NellMealDraftNumbers(calories: invalid, protein: "", carbs: "", fat: "")
            }
        }
    }

    @Test func invalidGramInputsFail() {
        for invalid in ["-1", "NaN", "inf", "1e6", "1.2.3", "1,2.3", "1000001"] {
            #expect(throws: NellMealDraftNumberError.invalidGrams("Protein")) {
                try NellMealDraftNumbers(calories: "", protein: invalid, carbs: "", fat: "")
            }
        }
    }

    @Test func checkedMealWriteRecordsMealAndEvent() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        let meal = Meal(rawText: "Lunch")
        meal.calories = 297
        try repo.addMealChecked(meal)
        #expect(repo.allMeals().count == 1)
        #expect(repo.allMeals().first?.rawText == "Lunch")
        #expect(repo.recentEvents().filter { $0.type == .mealLogged }.count == 1)
    }

    @Test func emptyProviderResponseCannotEraseExistingAmounts() {
        var draft = NellMealLogDraft(text: "Toast", calories: "50")
        let original = draft
        #expect(throws: NellDraftError.self) { try draft.apply(MealEstimate(), requestedFor: original) }
        #expect(draft == original)
    }

    @Test func changedEstimateRequiresReviewAndRepeatedDraftLeavesSourceAlone() throws {
        var draft = NellMealLogDraft(text: "Tea")
        let original = draft
        let estimate = MealEstimate(calories: 0, proteinGrams: 0, carbsGrams: nil, fatGrams: 0.0000001)
        try draft.apply(estimate, requestedFor: original)
        let saved = try draft.record()
        #expect(saved.fatGrams == 0.0000001 && saved.proteinGrams == 0 && saved.carbsGrams == nil)
        draft.text = "Tea with milk"
        #expect(draft.estimateNeedsReview)
        #expect(throws: NellDraftError.self) { try draft.record() }
        let copy = NellMealRepeatDraft(meal: saved)
        let numbers = try NellMealDraftNumbers(calories: copy.calories, protein: copy.protein,
                                               carbs: copy.carbs, fat: copy.fat)
        #expect(numbers.fat == saved.fatGrams && numbers.calories == 0 && numbers.carbs == nil)
        #expect(saved.rawText == "Tea" && saved.confidence == nil)
    }
}
