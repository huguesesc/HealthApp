import Foundation
import SwiftData

struct NellDraftError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum NellDraftNumber {
    static func whole(_ raw: String, in range: ClosedRange<Int>, field: String) throws -> Int? {
        let text = raw.trimmed
        guard !text.isEmpty else { return nil }
        guard text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int(text), range.contains(value) else {
            throw NellDraftError("Enter \(field) as a whole number from \(range.lowerBound) to \(range.upperBound).")
        }
        return value
    }

    static func decimal(_ raw: String, field: String) throws -> Double? {
        let text = raw.trimmed.replacingOccurrences(of: ",", with: ".")
        guard !text.isEmpty else { return nil }
        guard text.allSatisfy({ "0123456789.".contains($0) }),
              let value = Double(text), value.isFinite,
              value > 0 || text.allSatisfy({ $0 == "0" || $0 == "." }) else {
            throw NellDraftError("Enter \(field) as a number such as 12.5 or 12,5, or leave it blank.")
        }
        return value
    }
}

struct NellCheckInDraft: Equatable {
    var energy: Int?
    var mood: Int?
    var soreness: Int?
    var focus: Int?
    var stress: Int?
    var note = ""

    var isEmpty: Bool {
        [energy, mood, soreness, focus, stress].allSatisfy { $0 == nil } && note.trimmed.isEmpty
    }

    @MainActor func record() -> DailyCheckIn {
        DailyCheckIn(energy: energy, mood: mood, soreness: soreness, focus: focus, stress: stress,
                     note: note.trimmed.isEmpty ? nil : note.trimmed)
    }

    @MainActor static func validate(_ entry: DailyCheckIn) throws {
        let ratings = [entry.energy, entry.mood, entry.soreness, entry.focus, entry.stress,
                       entry.hunger, entry.screenTimeFeeling].compactMap { $0 }
        guard entry.modelContext == nil, !ratings.isEmpty || entry.note?.trimmed.isEmpty == false,
              ratings.allSatisfy({ (1...5).contains($0) }) else {
            throw NellDraftError("Choose a rating from 1 to 5 or add a note.")
        }
    }
}

struct NellSleepDraft: Equatable {
    var ratingDate: Date?
    var bedtime: Date?
    var wakeTime: Date?
    var quality: Int?
    var tiredness: Int?
    var naps = ""

    @MainActor func record(now: Date = .now) throws -> SleepEntry {
        let minutes = try NellDraftNumber.whole(naps, in: 0...1_440, field: "nap minutes")
        let entry = SleepEntry(date: wakeTime ?? ratingDate ?? now, bedtime: bedtime, wakeTime: wakeTime,
                               perceivedQuality: quality, napMinutes: minutes, tiredness: tiredness)
        try Self.validate(entry, now: now)
        return entry
    }

    @MainActor static func validate(_ entry: SleepEntry, now: Date = .now, calendar: Calendar = .current) throws {
        guard entry.modelContext == nil, entry.date <= now,
              [entry.perceivedQuality, entry.tiredness].compactMap({ $0 }).allSatisfy({ (1...5).contains($0) }),
              entry.napMinutes.map({ (0...1_440).contains($0) }) ?? true else {
            throw NellDraftError("Review the date, ratings and nap minutes.")
        }
        switch (entry.bedtime, entry.wakeTime) {
        case (nil, nil):
            guard entry.perceivedQuality != nil || entry.tiredness != nil || entry.napMinutes != nil else {
                throw NellDraftError("Add sleep times, a rating or nap minutes before saving.")
            }
        case let (bed?, wake?):
            guard bed < wake, wake <= now, calendar.isDate(entry.date, inSameDayAs: wake) else {
                throw NellDraftError("Check both dates. Wake time must be after bedtime and no later than now.")
            }
        default:
            throw NellDraftError("Enter both bedtime and wake time, or leave both blank.")
        }
    }
}

struct NellMeasurementDraft: Equatable {
    var date = Date.now
    var weight = ""
    var height = ""
    var note = ""

    @MainActor func record(units: CoachUnitSystem) throws -> BodyMetricEntry {
        let weightValue = try NellDraftNumber.decimal(weight, field: "weight")
        let heightValue = try NellDraftNumber.decimal(height, field: "height")
        let entry = BodyMetricEntry(timestamp: date,
            weightKilograms: weightValue.map { units == .metric ? $0 : $0 / 2.204_622_621_8 },
            heightCentimeters: heightValue.map { units == .metric ? $0 : $0 * 2.54 },
            note: note.trimmed.isEmpty ? nil : note.trimmed)
        try Self.validate(entry)
        return entry
    }

    @MainActor static func validate(_ entry: BodyMetricEntry) throws {
        guard entry.timestamp <= Date.now else {
            throw NellDraftError("Choose a measurement date no later than today.")
        }
        // A generous input ceiling also keeps downstream unit conversions representable.
        let values = [entry.weightKilograms, entry.heightCentimeters].compactMap { $0 }
        guard entry.modelContext == nil, !values.isEmpty,
              values.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 1_000_000 }) else {
            throw NellDraftError("Enter a positive weight, height or both. Check the units and size of each value.")
        }
    }
}

struct NellMealLogDraft: Equatable {
    var text = ""
    var timestamp = Date.now
    var calories = ""
    var protein = ""
    var carbs = ""
    var fat = ""
    var estimateNote: String?
    var estimatedDescription: String?

    var hasNumbers: Bool { [calories, protein, carbs, fat].contains { !$0.isEmpty } }
    var hasInput: Bool { !text.isEmpty || hasNumbers || estimateNote != nil || estimatedDescription != nil }

    var estimateNeedsReview: Bool {
        guard let estimatedDescription else { return false }
        return estimatedDescription != text.trimmed
    }

    func numbers() throws -> NellMealDraftNumbers {
        try NellMealDraftNumbers(calories: calories, protein: protein, carbs: carbs, fat: fat)
    }

    mutating func apply(_ estimate: MealEstimate, requestedFor original: Self) throws {
        guard self == original else {
            throw NellDraftError("Your draft changed during estimation. No values were overwritten.")
        }
        let grams = [estimate.proteinGrams, estimate.carbsGrams, estimate.fatGrams]
        guard estimate.calories != nil || grams.contains(where: { $0 != nil }),
              NellMealRepeatDraft.validNutrition(calories: estimate.calories, grams: grams) else {
            throw NellDraftError("The estimate returned invalid nutrition values. Enter them manually or try again.")
        }
        var next = self
        next.calories = estimate.calories.map(String.init) ?? ""
        next.protein = NellMealRepeatDraft.gramText(estimate.proteinGrams)
        next.carbs = NellMealRepeatDraft.gramText(estimate.carbsGrams)
        next.fat = NellMealRepeatDraft.gramText(estimate.fatGrams)
        next.estimateNote = "AI estimate. Review portions and values before saving."
        if let note = estimate.uncertaintyNote?.trimmed, !note.isEmpty {
            next.estimateNote = "AI estimate. " + note
        }
        next.estimatedDescription = text.trimmed
        self = next
    }

    @MainActor func record() throws -> Meal {
        guard timestamp <= Date.now else { throw NellDraftError("The meal date cannot be in the future.") }
        guard !text.trimmed.isEmpty else { throw NellDraftError("Describe your meal before saving.") }
        if estimateNeedsReview {
            throw NellDraftError("Review the nutrition values for the changed description.")
        }
        let numbers = try self.numbers()
        let meal = Meal(timestamp: timestamp, rawText: text.trimmed)
        meal.calories = numbers.calories
        meal.proteinGrams = numbers.protein
        meal.carbsGrams = numbers.carbs
        meal.fatGrams = numbers.fat
        meal.uncertaintyNote = estimateNote
        return meal
    }
}
