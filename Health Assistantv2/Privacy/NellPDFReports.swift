import Foundation
import SwiftData
import UIKit

enum NellPDFReportKind: String, CaseIterable, Identifiable {
    case nutrition, training, programme
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nutrition: "Nutrition report"
        case .training: "Workout history"
        case .programme: "Workout programme"
        }
    }
    var description: String {
        switch self {
        case .nutrition: "Daily recorded calories and macronutrients, with coverage for each metric."
        case .training: "Completed workout logs and their saved sets, with recording provenance."
        case .programme: "One saved workout plan, in movement order, with space to record actual performance."
        }
    }
}

enum NellPDFReportPeriod: Int, CaseIterable, Identifiable {
    case week = 7, month = 30, quarter = 90
    var id: Int { rawValue }
    var title: String { "\(rawValue) days" }
}

enum NellPDFReportError: Error {
    case invalidRange, tooManyRecords, tooManyPages, fileTooLarge, missingPlan
}

struct NellPDFReportBlock {
    let title: String
    let detail: String
}

struct NellPDFReportSnapshot {
    let kind: NellPDFReportKind
    let periodLabel: String
    let recordCount: Int
    let blocks: [NellPDFReportBlock]
}

@MainActor
enum NellPDFReports {
    static let recordLimit = 2_000
    static let pageLimit = 100
    static let byteLimit = 12_000_000

    /// A bounded, read-only snapshot of the selected local dates. No provider,
    /// profile, cycle record, AI conversation or HealthKit query is consulted.
    static func snapshot(kind: NellPDFReportKind, period: NellPDFReportPeriod,
                         endingOn date: Date = .now, includeDescriptions: Bool = false,
                         context: ModelContext, calendar: Calendar = .current) throws -> NellPDFReportSnapshot {
        let last = calendar.startOfDay(for: date)
        guard let start = calendar.date(byAdding: .day, value: 1 - period.rawValue, to: last),
              let end = calendar.date(byAdding: .day, value: 1, to: last), start < end else {
            throw NellPDFReportError.invalidRange
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let label = "\(formatter.string(from: start)) – \(formatter.string(from: last))"
        switch kind {
        case .programme:
            throw NellPDFReportError.missingPlan
        case .nutrition:
            var query = FetchDescriptor<Meal>(
                predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end },
                sortBy: [SortDescriptor(\Meal.timestamp)])
            query.fetchLimit = recordLimit + 1
            let meals = try context.fetch(query)
            guard meals.count <= recordLimit else { throw NellPDFReportError.tooManyRecords }
            let grouped = Dictionary(grouping: meals) { calendar.startOfDay(for: $0.timestamp) }
            let total = NellNutritionDay(date: last, samples: meals.map { NellNutritionSample(meal: $0) })
            var blocks: [NellPDFReportBlock] = [
                .init(title: "Period overview", detail: "\(meals.count) meal logs across \(grouped.count) of \(period.rawValue) days.\n" + metrics(total)),
                .init(title: "Reading these numbers", detail: "Only recorded amounts are summed. Missing values are not zero, and these logs cannot establish actual intake, calorie balance or target adherence. Portions may be estimates.")
            ]
            if meals.isEmpty {
                blocks.append(.init(title: "No meals recorded", detail: "No nutrition records were found for these dates."))
            }
            for day in grouped.keys.sorted() {
                let rows = grouped[day] ?? []
                let aggregate = NellNutritionDay(date: day, samples: rows.map { NellNutritionSample(meal: $0) })
                blocks.append(.init(title: formatter.string(from: day), detail: "\(rows.count) meal logs.\n" + metrics(aggregate)))
                if includeDescriptions {
                    for meal in rows {
                        let sample = NellNutritionDay(date: day, samples: [NellNutritionSample(meal: meal)])
                        blocks.append(.init(title: safeText(meal.rawText, limit: 180), detail: metrics(sample)))
                    }
                }
            }
            return .init(kind: kind, periodLabel: label, recordCount: meals.count, blocks: blocks)

        case .training:
            var query = FetchDescriptor<WorkoutSession>(
                predicate: #Predicate { $0.date >= start && $0.date < end },
                sortBy: [SortDescriptor(\WorkoutSession.date)])
            query.fetchLimit = recordLimit + 1
            let workouts = try context.fetch(query)
            guard workouts.count <= recordLimit else { throw NellPDFReportError.tooManyRecords }
            var count = workouts.count
            var setCount = 0
            var verified = 0
            var blocks: [NellPDFReportBlock] = []
            for workout in workouts {
                let sets = workout.sets.sorted { $0.order < $1.order }
                count += sets.count
                guard count <= recordLimit else { throw NellPDFReportError.tooManyRecords }
                setCount += sets.count
                verified += sets.filter { $0.individuallyRecorded == true }.count
                let name = includeDescriptions ? " · " + safeText(workout.type, limit: 90) : ""
                let duration = workout.durationMinutes.flatMap { (0...10_080).contains($0) ? "\($0) min" : nil } ?? "Duration not recorded"
                let effort = workout.perceivedEffort.flatMap { (1...10).contains($0) ? "\($0)/10 effort" : nil } ?? "Effort not recorded"
                blocks.append(.init(title: formatter.string(from: workout.date) + name, detail: "\(duration) · \(effort) · \(sets.count) saved sets"))
                for (index, set) in sets.enumerated() {
                    let reps = (0...1_000_000).contains(set.reps) ? "\(set.reps) reps" : "Reps unavailable"
                    let load = set.weightKilograms.flatMap { $0.isFinite && (0...1_000_000).contains($0) ? "\($0.formatted(.number.precision(.fractionLength(0...2)))) kg" : nil } ?? "Load not recorded"
                    let provenance = set.individuallyRecorded == true ? "Individually confirmed" :
                        (set.individuallyRecorded == false ? "Reconstructed" : "Manual or legacy; provenance unknown")
                    let exercise = includeDescriptions ? " · " + safeText(set.exerciseName, limit: 120) : ""
                    blocks.append(.init(title: "Set \(index + 1)" + exercise, detail: "\(reps) · \(load) · \(provenance)"))
                }
            }
            blocks.insert(.init(title: "Period overview", detail: "\(workouts.count) completed workout logs · \(setCount) saved sets · \(verified) individually confirmed sets.\nActive and unfinished sessions, training plans and movement feedback are not included."), at: 0)
            if workouts.isEmpty {
                blocks.append(.init(title: "No workouts recorded", detail: "No completed workout logs were found for these dates."))
            }
            return .init(kind: kind, periodLabel: label, recordCount: workouts.count, blocks: blocks)
        }
    }

    /// Programme is a snapshot of a single explicitly selected saved plan.
    /// No other plans, location/equipment inventory, workout history or profile
    /// are read. It contains prescribed targets, never invented actual results.
    static func programme(plan: WorkoutPlan, includeNotes: Bool = false) throws -> NellPDFReportSnapshot {
        let steps = plan.orderedSteps
        guard steps.count <= recordLimit else { throw NellPDFReportError.tooManyRecords }
        var overview = ["\(steps.count) planned movements", "Source: \(plan.source.displayName)"]
        if plan.isArchived { overview.append("Archived plan") }
        if let duration = plan.estimatedDurationMinutes, (1...1_440).contains(duration) {
            overview.append("Estimated duration: \(duration) min")
        }
        if let effort = plan.targetEffort, (1...10).contains(effort) {
            overview.append("Target effort: \(effort)/10")
        }
        var blocks: [NellPDFReportBlock] = [
            .init(title: safeText(plan.title, limit: 180), detail: overview.joined(separator: " · ")),
            .init(title: "Using this programme", detail: "These are your saved training targets, not a medical assessment or a record of completed exercise. Adjust to your ability and record actual results in the blank space.")
        ]
        if includeNotes {
            for (title, value) in [("Goal", plan.goalText), ("Location", plan.locationNameSnapshot), ("Plan notes", plan.notes)] {
                if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(.init(title: title, detail: safeText(value, limit: 600)))
                }
            }
        }
        if steps.isEmpty {
            blocks.append(.init(title: "No movements saved", detail: "Edit the plan in Nell to add movements before using it."))
        }
        for (index, step) in steps.enumerated() {
            var lines: [String] = [step.type.displayName]
            var targets: [String] = []
            if let n = step.sets, n > 0 { targets.append("\(n) sets") }
            if let n = step.reps, n > 0 { targets.append("\(n) reps") }
            if let n = step.durationSeconds, n > 0 { targets.append("\(n) sec duration") }
            if let n = step.targetWeightKilograms, n.isFinite, n >= 0 {
                targets.append("\(n.formatted(.number.precision(.fractionLength(0...2)))) kg")
            }
            if let n = step.distanceMeters, n.isFinite, n > 0 {
                targets.append("\(n.formatted(.number.precision(.fractionLength(0...1)))) m")
            }
            if let n = step.restSeconds, n >= 0 { targets.append("\(n) sec rest") }
            if step.side != .none { targets.append(step.side.displayName) }
            lines.append(targets.isEmpty ? "No numeric targets specified." : targets.joined(separator: " · "))
            if includeNotes {
                for (title, value) in [("Equipment", step.equipmentNameSnapshot), ("Instructions", step.instruction), ("Notes", step.notes)] {
                    if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        lines.append("\(title): \(safeText(value, limit: 300))")
                    }
                }
            }
            lines.append("Actual / notes: _____________________________________")
            blocks.append(.init(title: "\(index + 1). \(safeText(step.title, limit: 140))", detail: lines.joined(separator: "\n")))
        }
        return .init(kind: .programme, periodLabel: "Saved plan · \(plan.updatedAt.formatted(date: .abbreviated, time: .omitted))",
                     recordCount: steps.count, blocks: blocks)
    }

    private static func metrics(_ day: NellNutritionDay) -> String {
        func line(_ name: String, _ metric: NellNutritionMetric, _ unit: String) -> String {
            let number = metric.total.map { $0.formatted(.number.precision(.fractionLength(0...1))) + " " + unit } ?? "Not recorded"
            return "\(name): \(number) · \(metric.coverageLabel)"
        }
        return [line("Calories", day.calories, "kcal"), line("Protein", day.protein, "g"),
                line("Carbohydrates", day.carbs, "g"), line("Fat", day.fat, "g")].joined(separator: "\n")
    }

    /// Keep user-entered labels printable and bounded without silently passing
    /// control characters or arbitrarily long text into the page layout.
    private static func safeText(_ text: String, limit: Int) -> String {
        let prefix = String(text.unicodeScalars.prefix(limit))
        let clean = prefix.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        let safe = clean.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let result = String(String.UnicodeScalarView(safe))
        return (result.isEmpty ? "Untitled record" : result) + (text.unicodeScalars.count > limit ? " [shortened]" : "")
    }

    /// Print-friendly A4 document with a fixed light palette, real selectable
    /// text, repeated headers/footers and measured row pagination.
    static func render(_ report: NellPDFReportSnapshot) throws -> Data {
        let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        let margin: CGFloat = 42
        let width = page.width - 2 * margin
        let bottom = page.height - 65
        let green = UIColor(red: 0.18, green: 0.36, blue: 0.28, alpha: 1)
        let ink = UIColor(red: 0.10, green: 0.15, blue: 0.12, alpha: 1)
        let muted = UIColor(white: 0.31, alpha: 1)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.lineSpacing = 2

        func text(_ string: String, size: CGFloat, weight: UIFont.Weight, color: UIColor) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ])
        }
        func height(_ value: NSAttributedString) -> CGFloat {
            ceil(value.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height) + 2
        }
        func draw(_ value: NSAttributedString, y: CGFloat) {
            value.draw(with: CGRect(x: margin, y: y, width: width, height: height(value)),
                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: report.kind.title,
                               kCGPDFContextCreator as String: "Nell"]
        var pages = 0
        var tooLarge = false
        let data = UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { renderer in
            var y: CGFloat = 0
            @MainActor func newPage() {
                renderer.beginPage()
                pages += 1
                UIColor.white.setFill()
                renderer.cgContext.fill(page)
                draw(text("Nell", size: 15, weight: .semibold, color: green), y: 29)
                draw(text(report.kind.title, size: 26, weight: .bold, color: ink), y: 53)
                draw(text(report.periodLabel, size: 11, weight: .regular, color: muted), y: 92)
                green.withAlphaComponent(0.35).setFill()
                renderer.cgContext.fill(CGRect(x: margin, y: 118, width: width, height: 1))
                draw(text("Private · Recorded information, not medical advice · Page \(pages)",
                          size: 9, weight: .regular, color: muted), y: page.height - 40)
                y = 133
            }
            newPage()
            for block in report.blocks {
                let title = text(block.title, size: 12, weight: .semibold, color: green)
                let detail = text(block.detail, size: 10.5, weight: .regular, color: ink)
                let h = height(title) + height(detail) + 16
                guard h <= bottom - 133 else { tooLarge = true; break }
                if y + h > bottom {
                    guard pages < pageLimit else { tooLarge = true; break }
                    newPage()
                }
                draw(title, y: y)
                y += height(title) + 2
                draw(detail, y: y)
                y += height(detail) + 14
            }
        }
        guard !tooLarge else { throw NellPDFReportError.tooManyPages }
        guard data.count <= byteLimit else { throw NellPDFReportError.fileTooLarge }
        return data
    }
}
