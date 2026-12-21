import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellNutritionDiaryTests {
    @Test func targetsAreOptionalAndRejectZeroOrNegativeValues() throws {
        #expect(try NellNutritionTargets(calories: "", protein: "", carbs: "", fat: "").isEmpty)
        #expect(throws: (any Error).self) {
            try NellNutritionTargets(calories: "0", protein: "", carbs: "", fat: "")
        }
        #expect(throws: (any Error).self) {
            try NellNutritionTargets(calories: "", protein: "-2", carbs: "", fat: "")
        }
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        let targets = try NellNutritionTargets(calories: "2200", protein: "125,5", carbs: "", fat: "")
        try repo.saveNutritionTargets(targets)
        #expect(repo.existingProfile()?.nutritionTargets == targets)
        try repo.saveNutritionTargets(NellNutritionTargets())
        #expect(repo.existingProfile()?.nutritionTargets.isEmpty == true)
    }

    @Test func sevenDaysPreserveMissingValuesAndExplicitZero() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let end = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 29)))
        let previous = try #require(calendar.date(byAdding: .day, value: -1, to: end))
        let samples = [
            NellNutritionSample(date: end, calories: 300, protein: 0),
            NellNutritionSample(date: end),
            NellNutritionSample(date: previous, protein: 20)
        ]
        let days = NellNutritionDay.lastSeven(samples: samples, endingOn: end, calendar: calendar)
        #expect(days.count == 7)
        #expect(days.last?.calories.total == 300)
        #expect(days.last?.calories.recordedCount == 1)
        #expect(days.last?.mealCount == 2)
        #expect(days.last?.protein.total == 0)
        #expect(days[5].calories.total == nil)
        #expect(days[5].protein.total == 20)
        #expect(days[0].mealCount == 0)
        #expect(days[0].calories.total == nil)
    }

    @Test func retrospectiveMealUpdatesCorrectRollup() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        let date = try #require(Calendar.current.date(byAdding: .day, value: -2, to: .now))
        let meal = Meal(timestamp: date, rawText: "Past meal")
        meal.calories = 500
        try repo.addMealChecked(meal)
        try repo.addMealChecked(Meal(timestamp: date, rawText: "Unknown calories"))
        #expect(repo.mealsToday().isEmpty)
        let rollup = try #require(repo.recentRollupSnapshots().first)
        #expect(Calendar.current.isDate(rollup.date, inSameDayAs: date))
        #expect(rollup.mealsLogged == 2)
        #expect(rollup.totalCalories == 500)
        #expect(rollup.calorieRecordsCount == 1)
    }

    @Test func repeatDraftDoesNotTurnUnknownIntoZero() {
        let meal = Meal(rawText: "Toast")
        meal.proteinGrams = 0
        meal.fatGrams = 4.25
        let draft = NellMealRepeatDraft(meal: meal)
        #expect(draft.description == "Toast")
        #expect(draft.calories.isEmpty)
        #expect(draft.protein == "0")
        #expect(draft.fat == "4.25")
    }

    @Test func todayFollowsMidnightButSelectedHistoryKeepsItsCivilDate() throws {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let now = try #require(c.date(from: DateComponents(year: 2024, month: 3, day: 31, hour: 23)))
        let tomorrow = now.addingTimeInterval(3600)
        var selection = NellDiarySelection()
        #expect(selection.date(now: tomorrow, calendar: c) == tomorrow)
        let past = try #require(c.date(from: DateComponents(year: 2024, month: 3, day: 29, hour: 1)))
        selection.select(past, now: now, calendar: c)
        #expect(selection.date(now: tomorrow, calendar: c) == past)
        c.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(c.component(.day, from: selection.date(now: tomorrow, calendar: c)) == 29)
        selection.select(tomorrow, now: tomorrow, calendar: c)
        let later = tomorrow.addingTimeInterval(86_400)
        #expect(selection.date(now: later, calendar: c) == later)
    }

    @Test func confirmedProposalRetainsCategoricalProvenanceAndPartialAmounts() throws {
        let item = MealItemBreakdown(food: "Tea", grams: 1.25, calories: 0, carbsGrams: 0)
        let proposal = MealProposal(description: "Tea", items: [item], calories: 0,
                                    proteinGrams: 0.125, fatGrams: 0, confidence: "medium")
        #expect(NellCoachProposalValidation.meal(proposal))
        let meal = proposal.estimatedMeal()
        #expect(meal.confidence == nil && meal.uncertaintyNote?.contains("medium") == true)
        let json = try #require(meal.itemBreakdownJSON)
        let items = try JSONDecoder().decode([MealItemBreakdown].self, from: Data(json.utf8))
        #expect(items == [item])
        let repeated = NellMealRepeatDraft(meal: meal)
        #expect(repeated.calories == "0" && repeated.carbs == "" && repeated.fat == "0")
        #expect(repeated.protein == "0.125")
        let day = NellNutritionDay(date: meal.timestamp, samples: [NellNutritionSample(meal: meal)])
        #expect(day.calories.total == 0 && day.carbs.total == nil && day.fat.total == 0)
    }
}
