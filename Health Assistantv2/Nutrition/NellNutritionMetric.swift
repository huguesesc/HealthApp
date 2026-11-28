import Foundation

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

    func formatted(unit: String) -> String {
        guard let total else { return "—" }
        return "\(total.formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
    }
}
