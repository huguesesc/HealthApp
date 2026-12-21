import Charts
import SwiftUI

struct NellExerciseHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    let title: String
    let exerciseID: String?
    @State private var sessions: [NellExercisePerformanceSession] = []
    @State private var loading = true
    @State private var metric: Metric = .weight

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
            NellSectionHeader(title: title, subtitle: "Compare your own recorded sessions over time.")
            if loading {
                ProgressView("Loading history…")
            } else if sessions.isEmpty {
                NellEmptyState(title: "No matching history", message: "Record this movement during a workout to see its history here.", systemImage: "chart.line.uptrend.xyaxis")
            } else {
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        Picker("Performance metric", selection: $metric) {
                            ForEach(Metric.allCases) { value in Text(value.rawValue).tag(value) }
                        }
                        .pickerStyle(.segmented)
                        let plotted = sessions.filter { metric.value($0) != nil }.reversed()
                        if plotted.isEmpty {
                            Text("No usable values recorded for this metric.")
                                .font(Theme.FontToken.secondaryBody)
                                .foregroundStyle(NellPalette.textSecondary)
                        } else {
                            Chart(Array(plotted)) { session in
                                if let value = metric.value(session) {
                                    PointMark(x: .value("Date", session.date), y: .value(metric.unit, value))
                                        .foregroundStyle(NellPalette.primary)
                                        .symbolSize(60)
                                        .accessibilityLabel(session.date.formatted(date: .abbreviated, time: .omitted))
                                        .accessibilityValue("\(value.formatted()) \(metric.unit)")
                                }
                            }
                            .frame(height: 190)
                            .accessibilityLabel("Recorded \(metric.rawValue.lowercased()) over time")
                        }
                        Text("Each point represents one workout. Individual and manual or legacy sets count. Reconstructed sets are excluded. Load and reps show the highest recorded value. Volume sums sets with both load and reps.")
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
                            Text("Volume \(session.summary.volumeLabel) · \(session.summary.coverage)")
                                .font(Theme.FontToken.caption)
                            ForEach(session.sets) { set in
                                HStack {
                                    Text("Set \(set.ordinal)")
                                    Spacer()
                                    Text(NellExercisePerformance.setLabel(reps: set.reps, weight: set.weight))
                                }
                                .font(Theme.FontToken.secondaryBody)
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
        .task {
            sessions = await NellExercisePerformance.load(title: title, exerciseID: exerciseID,
                repository: HealthDataRepository(context: modelContext))
            loading = false
        }
    }
}
