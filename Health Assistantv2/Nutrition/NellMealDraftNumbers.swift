import Foundation

enum NellMealDraftNumberError: LocalizedError, Equatable {
    case invalidCalories
    case invalidGrams(String)

    var errorDescription: String? {
        switch self {
        case .invalidCalories:
            return "Calories must be a whole number from 0 to 1,000,000, or left blank."
        case .invalidGrams(let field):
            return "\(field) must be a non-negative number up to 1,000,000 g, or left blank."
        }
    }
}

/// Input validation, not a nutritional recommendation. The deliberately high
/// magnitude ceiling protects the persisted data from accidental huge pastes.
struct NellMealDraftNumbers: Equatable {
    let calories: Int?
    let protein: Double?
    let carbs: Double?
    let fat: Double?

    private static let maximum = 1_000_000

    init(calories: String, protein: String, carbs: String, fat: String) throws {
        self.calories = try Self.parseCalories(calories)
        self.protein = try Self.parseGrams(protein, field: "Protein")
        self.carbs = try Self.parseGrams(carbs, field: "Carbohydrates")
        self.fat = try Self.parseGrams(fat, field: "Fat")
    }

    private static func parseCalories(_ raw: String) throws -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard text.allSatisfy({ "0123456789".contains($0) }),
              let number = Int(text), (0...maximum).contains(number) else {
            throw NellMealDraftNumberError.invalidCalories
        }
        return number
    }

    private static func parseGrams(_ raw: String, field: String) throws -> Double? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // Accept a decimal comma or point, but not ambiguous grouped numbers,
        // scientific notation, negatives, infinities or non-numeric text.
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        guard normalized.allSatisfy({ "0123456789.".contains($0) }),
              let number = Double(normalized), number.isFinite,
              number >= 0, number <= Double(maximum) else {
            throw NellMealDraftNumberError.invalidGrams(field)
        }
        return number
    }
}
