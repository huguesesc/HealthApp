import Foundation

enum NellMeasurementFormat {
    static func value(_ value: Double?, unit: String, missing: String = "—") -> String {
        guard let value, value.isFinite, value >= 0 else { return missing }
        // Never render a small positive amount as an explicit zero.
        let threshold = 0.000001
        let number = value > 0 && value < threshold
            ? "<" + threshold.formatted(.number.precision(.fractionLength(6)))
            : value.formatted(.number.precision(.fractionLength(0...6)))
        return "\(number) \(unit)"
    }
}

/// A sum of recorded values, not an estimate of unrecorded meals.
/// Invalid legacy values are treated as missing rather than displayed as intake.
struct NellNutritionMetric: Equatable {
    let total: Double?
    let recordedCount: Int
    let mealCount: Int

    init(_ values: [Double?]) {
        let recorded = values.compactMap { $0 }.filter { $0.isFinite && $0 >= 0 }
        mealCount = values.count
        recordedCount = recorded.count
        let sum = recorded.reduce(0, +)
        total = !recorded.isEmpty && sum.isFinite ? sum : nil
    }

    var coverageLabel: String {
        guard mealCount > 0 else { return "No meals logged" }
        guard total != nil else { return "Not recorded" }
        if recordedCount == mealCount {
            return mealCount == 1 ? "1 of 1 meal" : "All \(mealCount) meals"
        }
        return "\(recordedCount) of \(mealCount) meals"
    }

    func formatted(unit: String, missing: String = "—") -> String {
        NellMeasurementFormat.value(total, unit: unit, missing: missing)
    }

    static func macros(protein: Double?, carbs: Double?, fat: Double?) -> String? {
        guard protein != nil || carbs != nil || fat != nil else { return nil }
        return [
            "P " + NellMeasurementFormat.value(protein, unit: "g"),
            "C " + NellMeasurementFormat.value(carbs, unit: "g"),
            "F " + NellMeasurementFormat.value(fat, unit: "g")
        ].joined(separator: " · ")
    }
}
