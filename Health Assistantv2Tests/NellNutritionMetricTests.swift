import Testing
@testable import Health_Assistantv2

@MainActor
struct NellNutritionMetricTests {
    @Test func missingValuesAreNotZero() {
        let empty = NellNutritionMetric([])
        #expect(empty.total == nil)
        #expect(empty.coverageLabel == "No meals logged")
        let unknown = NellNutritionMetric([nil, nil])
        #expect(unknown.total == nil)
        #expect(unknown.coverageLabel == "Not recorded")
    }

    @Test func partialValuesCarryCoverage() {
        let metric = NellNutritionMetric([350, nil, 200])
        #expect(metric.total == 550)
        #expect(metric.recordedCount == 2)
        #expect(metric.mealCount == 3)
        #expect(metric.coverageLabel == "2 of 3 meals")
    }

    @Test func aRecordedZeroIsDifferentFromMissing() {
        let metric = NellNutritionMetric([0])
        #expect(metric.total == 0)
        #expect(metric.coverageLabel == "1 of 1 meal")
    }

    @Test func invalidLegacyValuesAreExcluded() {
        let metric = NellNutritionMetric([-5, .infinity, .nan, 12])
        #expect(metric.total == 12)
        #expect(metric.recordedCount == 1)
        #expect(metric.coverageLabel == "1 of 4 meals")
    }

    @Test func completeValuesAreSummed() {
        let metric = NellNutritionMetric([20.5, 10.5])
        #expect(metric.total == 31)
        #expect(metric.coverageLabel == "All 2 meals")
    }

    @Test func overflowingTotalsAreNotDisplayed() {
        let metric = NellNutritionMetric([.greatestFiniteMagnitude, .greatestFiniteMagnitude])
        #expect(metric.total == nil)
        #expect(metric.coverageLabel == "Not recorded")
    }

    @Test func fractionalIngredientsKeepZerosAndMarkOnlyMissingMacros() {
        let amount = NellMeasurementFormat.value(0.125, unit: "g")
        #expect(amount != "0 g" && amount != "—")
        let macros = NellNutritionMetric.macros(protein: 0.125, carbs: nil, fat: 0)
        #expect(macros == "P \(amount) · C — · F 0 g")
        #expect(NellNutritionMetric.macros(protein: nil, carbs: nil, fat: nil) == nil)
        #expect(NellMeasurementFormat.value(.nan, unit: "g") == "—")
        #expect(NellMeasurementFormat.value(0.0000001, unit: "g") != "0 g")
    }
}
