import Charts
import SwiftUI

struct NellExerciseHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    let title: String
    let exerciseID: String?
    @State private var sessions: [NellExercisePerformanceSession] = []
    @State private var loading = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var metric: Metric = .weight
    @State private var selectedDate: Date?

    private enum Metric: String, CaseIterable, Identifiable {
        case weight = "Load", reps = "Reps", volume = "Volume"
        var id: String { rawValue }
        var unit: String { self == .reps ? "reps" : (self == .weight ? "kg" : "kg × reps") }
        func value(_ session: NellExercisePerformanceSession) -> Double? {
            switch self {
            case .weight: session.maxWeight
            case .reps: session.bestReps
            case .volume: session.volume
            }
        }
    }

    var body: some View {
        NellScreen {
            NellCompanionStage(pose: sessions.isEmpty ? .steady : .progress, size: 82) {
                NellSectionHeader(title: title, subtitle: "Compare your own recorded sessions over time.")
            }
            if loading {
                ProgressView("Loading history…")
            } else if sessions.isEmpty {
                NellEmptyState(title: "No matching history", message: "Record this movement during a workout to see its history here.", systemImage: "chart.line.uptrend.xyaxis")
            } else {
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        if typeSize >= .xxLarge {
                            metricPicker.pickerStyle(.menu)
                        } else {
                            NellMetricSegments(label: "Performance metric", values: Metric.allCases, selection: $metric)
                        }
                        performancePlot
                        Text("Each dot is a workout. Load and reps show the highest value. Volume includes sets with both values. Individual, manual and legacy sets count. Reconstructed sets are excluded.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }

                NellSectionHeader(title: "Session history", subtitle: "\(sessions.count) matching workouts")
                ForEach(sessions) { session in
                    NellCard {
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text(session.workout).font(Theme.FontToken.cardTitle)
                            Text(session.date, format: .dateTime.month(.wide).day().year())
                                .font(Theme.FontToken.caption)
                                .foregroundStyle(NellPalette.textSecondary)
                            Text(session.volumeCaption)
                                .font(Theme.FontToken.caption.monospacedDigit())
                                .foregroundStyle(NellPalette.textSecondary)
                            Divider()
                            ForEach(session.sets) { set in
                                NellAdaptiveRow {
                                    Text("Set \(set.ordinal)")
                                    Spacer()
                                    Text(NellExercisePerformance.setLabel(reps: set.reps, weight: set.weight))
                                }
                                .font(Theme.FontToken.secondaryBody.monospacedDigit())
                                Text(set.provenance)
                                    .font(Theme.FontToken.caption)
                                    .foregroundStyle(NellPalette.textSecondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Exercise history")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: metric) { selectedDate = nil }
        .task {
            sessions = await NellExercisePerformance.load(title: title, exerciseID: exerciseID,
                repository: HealthDataRepository(context: modelContext))
            loading = false
        }
    }

    private var metricPicker: some View {
        Picker("Performance metric", selection: $metric) {
            ForEach(Metric.allCases) { value in Text(value.rawValue).tag(value) }
        }
    }

    private func columnGradient(selected: Bool) -> LinearGradient {
        let tint = selected ? NellPalette.primary : NellPalette.sleep
        return LinearGradient(colors: [tint.opacity(selected ? 0.45 : 0.23), tint.opacity(0.025)],
                              startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder
    private var performancePlot: some View {
        let plotted = sessions.filter { metric.value($0) != nil }
        let selected = selectedDate.flatMap { date in
            plotted.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        if let focus = selected ?? plotted.first, let value = metric.value(focus),
           let first = plotted.last, let latest = plotted.first {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("\(selected == nil ? "Latest recorded" : "Selected workout") · \(focus.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(Theme.FontToken.eyebrow)
                    .foregroundStyle(NellPalette.textSecondary)
                Text(NellMeasurementFormat.value(value, unit: metric.unit))
                    .font(Theme.FontToken.tileValue)
                    .foregroundStyle(NellPalette.primary)
            }

            // Discrete workouts only. An interpolated line would imply measurements between sessions.
            Chart(Array(plotted.reversed())) { session in
                if let amount = metric.value(session) {
                    BarMark(x: .value("Date", session.date),
                            yStart: .value(metric.unit, 0.0), yEnd: .value(metric.unit, amount),
                            width: .fixed(16))
                        .foregroundStyle(columnGradient(selected: session.id == focus.id))
                        .accessibilityHidden(true)
                    if session.id == focus.id {
                        PointMark(x: .value("Date", session.date), y: .value(metric.unit, amount))
                            .foregroundStyle(NellPalette.primary.opacity(0.18))
                            .symbolSize(490)
                            .accessibilityHidden(true)
                    }
                    PointMark(x: .value("Date", session.date), y: .value(metric.unit, amount))
                        .foregroundStyle(session.id == focus.id ? NellPalette.primary : NellPalette.sleep)
                        .symbolSize(session.id == focus.id ? 100 : 48)
                        .accessibilityLabel(session.date.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue("\(amount.formatted()) \(metric.unit)")
                }
            }
            .chartXScale(range: .plotDimension(startPadding: 16, endPadding: 16))
            .chartXSelection(value: $selectedDate)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                        .foregroundStyle(NellPalette.textTertiary.opacity(0.35))
                    AxisValueLabel()
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
            .frame(height: typeSize.isAccessibilitySize ? 240 : 160)
            .accessibilityLabel("Recorded \(metric.rawValue.lowercased()) over time")

            // The endpoint labels live outside the plot so neither can be clipped by the axis.
            HStack {
                Text(first.date, format: .dateTime.month(.abbreviated).day().year())
                if !Calendar.current.isDate(first.date, inSameDayAs: latest.date) {
                    Spacer()
                    Text(latest.date, format: .dateTime.month(.abbreviated).day().year())
                }
            }
            .font(Theme.FontToken.caption)
            .foregroundStyle(NellPalette.textSecondary)
        } else {
            Text("No usable values recorded for this metric.")
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }
}
