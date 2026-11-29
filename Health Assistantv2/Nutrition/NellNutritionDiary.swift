import Foundation
import SwiftData

struct NellMealRepeatDraft {
    let description: String
    let calories: String
    let protein: String
    let carbs: String
    let fat: String

    init(meal: Meal) {
        description = meal.rawText
        calories = meal.calories.flatMap { (0...1_000_000).contains($0) ? String($0) : nil } ?? ""
        protein = Self.gramText(meal.proteinGrams)
        carbs = Self.gramText(meal.carbsGrams)
        fat = Self.gramText(meal.fatGrams)
    }

    static func gramText(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value <= 1_000_000 else { return "" }
        return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(0...6)))
    }

    static func validNutrition(calories: Int?, grams: [Double?]) -> Bool {
        (calories.map { (0...1_000_000).contains($0) } ?? true) &&
            grams.compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1_000_000 }
    }
}

enum NellNutritionTargetError: LocalizedError {
    case nonPositive
    var errorDescription: String? { "Targets must be positive numbers, or left blank." }
}

struct NellNutritionTargets: Equatable {
    var calories: Int?
    var protein: Double?
    var carbs: Double?
    var fat: Double?

    init(calories: Int? = nil, protein: Double? = nil, carbs: Double? = nil, fat: Double? = nil) {
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }

    init(calories: String, protein: String, carbs: String, fat: String) throws {
        let numbers = try NellMealDraftNumbers(calories: calories, protein: protein, carbs: carbs, fat: fat)
        guard (numbers.calories.map { $0 > 0 } ?? true),
              [numbers.protein, numbers.carbs, numbers.fat].compactMap({ $0 }).allSatisfy({ $0 > 0 }) else {
            throw NellNutritionTargetError.nonPositive
        }
        self.init(calories: numbers.calories, protein: numbers.protein, carbs: numbers.carbs, fat: numbers.fat)
    }

    var isEmpty: Bool {
        calories == nil && protein == nil && carbs == nil && fat == nil
    }

    var isValid: Bool {
        NellMealRepeatDraft.validNutrition(calories: calories, grams: [protein, carbs, fat]) &&
            (calories.map { $0 > 0 } ?? true) &&
            [protein, carbs, fat].compactMap { $0 }.allSatisfy { $0 > 0 }
    }
}

extension HealthProfile {
    var nutritionTargets: NellNutritionTargets {
        func positive(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value > 0, value <= 1_000_000 else { return nil }
            return value
        }
        return NellNutritionTargets(
            calories: nutritionCalorieTarget.flatMap { (1...1_000_000).contains($0) ? $0 : nil },
            protein: positive(nutritionProteinTarget),
            carbs: positive(nutritionCarbTarget),
            fat: positive(nutritionFatTarget)
        )
    }
}

extension HealthDataRepository {
    func saveNutritionTargets(_ targets: NellNutritionTargets) throws {
        guard targets.isValid else { throw NellNutritionTargetError.nonPositive }
        let existing = existingProfile()
        let profile = existing ?? HealthProfile()
        let old = (profile.nutritionCalorieTarget, profile.nutritionProteinTarget,
                   profile.nutritionCarbTarget, profile.nutritionFatTarget, profile.updatedAt)
        if existing == nil { context.insert(profile) }
        profile.nutritionCalorieTarget = targets.calories
        profile.nutritionProteinTarget = targets.protein
        profile.nutritionCarbTarget = targets.carbs
        profile.nutritionFatTarget = targets.fat
        profile.updatedAt = .now
        do {
            try context.save()
        } catch {
            if existing == nil {
                context.delete(profile)
            } else {
                profile.nutritionCalorieTarget = old.0
                profile.nutritionProteinTarget = old.1
                profile.nutritionCarbTarget = old.2
                profile.nutritionFatTarget = old.3
                profile.updatedAt = old.4
            }
            throw error
        }
    }
}

struct NellNutritionSample {
    let date: Date
    let calories: Double?
    let protein: Double?
    let carbs: Double?
    let fat: Double?

    init(date: Date, calories: Double? = nil, protein: Double? = nil, carbs: Double? = nil, fat: Double? = nil) {
        self.date = date
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }

    init(meal: Meal) {
        self.init(date: meal.timestamp, calories: meal.calories.map(Double.init),
                  protein: meal.proteinGrams, carbs: meal.carbsGrams, fat: meal.fatGrams)
    }
}

struct NellNutritionDay: Identifiable {
    let date: Date
    let calories: NellNutritionMetric
    let protein: NellNutritionMetric
    let carbs: NellNutritionMetric
    let fat: NellNutritionMetric
    var id: Date { date }
    var mealCount: Int { calories.mealCount }

    init(date: Date, samples: [NellNutritionSample]) {
        self.date = date
        calories = NellNutritionMetric(samples.map(\.calories))
        protein = NellNutritionMetric(samples.map(\.protein))
        carbs = NellNutritionMetric(samples.map(\.carbs))
        fat = NellNutritionMetric(samples.map(\.fat))
    }

    /// Seven calendar days, oldest first; absence and explicit zero remain
    /// different states. Group once instead of rescanning every day.
    static func lastSeven(samples: [NellNutritionSample], endingOn date: Date, calendar: Calendar = .current) -> [NellNutritionDay] {
        let end = calendar.startOfDay(for: date)
        let grouped = Dictionary(grouping: samples) { calendar.startOfDay(for: $0.date) }
        return (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: end) else { return nil }
            return NellNutritionDay(date: day, samples: grouped[day] ?? [])
        }
    }
}
