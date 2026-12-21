import Foundation
import PDFKit
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellPDFReportTests {
    private func calendar() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    @Test func nutritionReportDistinguishesMissingFromZeroAndExcludesOtherDates() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let end = Date(timeIntervalSince1970: 1_767_312_000)
        let day = calendar().startOfDay(for: end)
        let meal = Meal(timestamp: day, rawText: "Private meal description")
        meal.calories = 0
        context.insert(meal)
        context.insert(Meal(timestamp: day.addingTimeInterval(60), rawText: "Unknown food"))
        context.insert(Meal(timestamp: day.addingTimeInterval(-8 * 86400), rawText: "Outside dates"))
        context.insert(NellCycleDay(dayKey: "2026-01-01", flow: .light, symptoms: [], note: "Private cycle note"))
        try context.save()
        let report = try NellPDFReports.snapshot(kind: .nutrition, period: .week, endingOn: end,
            context: context, calendar: calendar())
        #expect(report.recordCount == 2)
        let doc = try #require(PDFDocument(data: NellPDFReports.render(report)))
        let text = try #require(doc.string)
        #expect(text.contains("0 kcal"))
        #expect(text.contains("Not recorded"))
        #expect(!text.contains("Private meal description"))
        #expect(!text.contains("Private cycle note"))
        #expect(!text.contains("Outside dates"))
        #expect(doc.pageCount >= 1)
    }

    @Test func trainingReportUsesSavedSetProvenanceAndExplicitDescriptionOptIn() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let set = ExerciseSet(exerciseName: "Synthetic squat", reps: 8, weightKilograms: 14)
        set.individuallyRecorded = true
        let reconstructed = ExerciseSet(exerciseName: "Synthetic press", reps: 5)
        reconstructed.individuallyRecorded = false
        context.insert(WorkoutSession(type: "Synthetic session", sets: [set, reconstructed]))
        context.insert(ActiveWorkoutSession(titleSnapshot: "Unfinished secret session"))
        try context.save()
        let report = try NellPDFReports.snapshot(kind: .training, period: .week, includeDescriptions: true, context: context)
        let document = try #require(PDFDocument(data: NellPDFReports.render(report)))
        let text = try #require(document.string)
        #expect(text.contains("Synthetic squat"))
        #expect(text.contains("14 kg"))
        #expect(text.contains("Individually confirmed"))
        #expect(text.contains("Reconstructed"))
        #expect(!text.contains("Unfinished secret session"))
        let privateReport = try NellPDFReports.snapshot(kind: .training, period: .week, context: context)
        let privatePDF = try #require(PDFDocument(data: NellPDFReports.render(privateReport)))
        #expect(privatePDF.string?.contains("Synthetic squat") == false)
    }

    @Test func multiPageReportsRetainFinalRowAndPageFooters() throws {
        let report = NellPDFReportSnapshot(kind: .nutrition, periodLabel: "Synthetic date range", recordCount: 90,
            blocks: (0..<90).map { .init(title: "Synthetic row \($0)", detail: "Calories: Not recorded\nProtein: Not recorded\nCarbohydrates: Not recorded\nFat: Not recorded") })
        let doc = try #require(PDFDocument(data: NellPDFReports.render(report)))
        #expect(doc.pageCount > 1)
        #expect(doc.string?.contains("Synthetic row 89") == true)
        for index in 0..<doc.pageCount {
            let page = try #require(doc.page(at: index))
            #expect(page.string?.contains("Page \(index + 1)") == true)
            #expect(abs(page.bounds(for: .mediaBox).width - 595.28) < 1)
        }
    }

    @Test func emptyReportIsValidAndDoesNotInventValues() throws {
        let controller = PersistenceController(inMemory: true)
        let report = try NellPDFReports.snapshot(kind: .training, period: .week, context: controller.container.mainContext)
        #expect(report.recordCount == 0)
        let doc = try #require(PDFDocument(data: NellPDFReports.render(report)))
        #expect(doc.string?.contains("No workouts recorded") == true)
    }

    @Test func programmePreservesMovementOrderAndOnlySelectedPlan() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let plan = WorkoutPlan(title: "Synthetic strength", goalText: "Private goal",
            notes: "Private plan note", estimatedDurationMinutes: 45,
            targetEffort: 6, locationNameSnapshot: "Private home")
        context.insert(plan)
        context.insert(WorkoutStep(order: 1, type: .exercise, title: "Squat",
            instruction: "Private instruction", sets: 3, reps: 8,
            targetWeightKilograms: 14, restSeconds: 90, notes: "Private step note", plan: plan))
        context.insert(WorkoutStep(order: 0, type: .warmUp, title: "Easy walk",
            durationSeconds: 300, plan: plan))
        context.insert(WorkoutPlan(title: "Unrelated plan"))
        try context.save()

        let report = try NellPDFReports.programme(plan: plan)
        #expect(report.kind == .programme)
        #expect(report.recordCount == 2)
        let doc = try #require(PDFDocument(data: NellPDFReports.render(report)))
        let text = try #require(doc.string)
        #expect(text.contains("1. Easy walk"))
        #expect(text.contains("2. Squat"))
        #expect(text.contains("3 sets"))
        #expect(text.contains("8 reps"))
        #expect(text.contains("14 kg"))
        #expect(text.contains("90 sec rest"))
        #expect(text.contains("Actual / notes"))
        #expect(!text.contains("Private home"))
        #expect(!text.contains("Private goal"))
        #expect(!text.contains("Private instruction"))
        #expect(!text.contains("Unrelated plan"))
        let detailed = try NellPDFReports.programme(plan: plan, includeNotes: true)
        let detailedPDF = try #require(PDFDocument(data: NellPDFReports.render(detailed)))
        #expect(detailedPDF.string?.contains("Private goal") == true)
        #expect(detailedPDF.string?.contains("Private instruction") == true)
        #expect(detailedPDF.string?.contains("Private home") == true)
    }

    @Test func programmeWithoutSelectionDoesNotFallBackToOtherData() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        #expect(throws: NellPDFReportError.self) {
            try NellPDFReports.snapshot(kind: .programme, period: .week, context: context)
        }
        let plan = WorkoutPlan(title: "Empty plan")
        context.insert(plan)
        try context.save()
        let report = try NellPDFReports.programme(plan: plan)
        #expect(report.recordCount == 0)
        let doc = try #require(PDFDocument(data: NellPDFReports.render(report)))
        #expect(doc.string?.contains("No movements saved") == true)
    }

    @Test func reportsSharePartialCoverageAndExcludeReconstructedLoads() throws {
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let reconstructed = ExerciseSet(exerciseName: "Plan", reps: 20, weightKilograms: 100)
        reconstructed.individuallyRecorded = false
        let legacy = ExerciseSet(exerciseName: "Manual", reps: 3, weightKilograms: 5)
        let unknown = ExerciseSet(exerciseName: "Missing", reps: 6)
        context.insert(WorkoutSession(date: day, type: "Plan", durationMinutes: -3, sets: [reconstructed]))
        context.insert(WorkoutSession(date: day, type: "Mixed", durationMinutes: 10, sets: [legacy, unknown]))
        let meal = Meal(timestamp: day, rawText: "Sample")
        meal.proteinGrams = 0.125
        meal.carbsGrams = 0
        context.insert(meal)
        try context.save()
        let training = try NellPDFReports.snapshot(kind: .training, period: .week, endingOn: day,
                                                  context: context, calendar: calendar())
        let overview = try #require(training.blocks.first?.detail)
        #expect(overview.contains("Volume 15 kg") && overview.contains("1 of 2 eligible sets"))
        #expect(overview.contains("1 reconstructed excluded") && overview.contains("2 manual or legacy"))
        #expect(overview.contains("10 min") && overview.contains("1 of 2 workouts"))
        #expect(training.blocks.contains { $0.detail.contains("Volume —") })
        let nutrition = try NellPDFReports.snapshot(kind: .nutrition, period: .week, endingOn: day,
                                                   context: context, calendar: calendar())
        let totals = try #require(nutrition.blocks.first?.detail)
        #expect(totals.contains(NellMeasurementFormat.value(0.125, unit: "g")))
        #expect(totals.contains("Carbohydrates: 0 g") && totals.contains("Fat: Not recorded"))
    }
}
