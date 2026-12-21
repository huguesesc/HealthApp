import SwiftData
import SwiftUI

/// Progress derived only from completed workout records already stored on device.
struct NellProgressView: View {
    @Query(sort: \WorkoutSession.date, order: .reverse)
    private var sessions: [WorkoutSession]

    @State private var reference = Date.now

    var body: some View {
        let calendar = Calendar.current
        let current = NellProgressCalculation.week(sessions, containing: reference, calendar: calendar)
        let previous = NellProgressCalculation.week(sessions, containing: reference, calendar: calendar, previous: true)
        NellScreen {
            ProgressHeader()

            if sessions.isEmpty {
                NellEmptyState(
                    title: "No workout progress yet",
                    message: "Completed and manually logged workouts will appear here.",
                    systemImage: "chart.line.uptrend.xyaxis"
                )
            } else {
                WeeklySummarySection(summary: NellWorkoutSummary(current),
                                     comparisonText: comparisonText(current.count - previous.count))

                ActivityTrendSection(days: NellProgressCalculation.lastSeven(sessions,
                    endingOn: reference, calendar: calendar))

                RecentWorkoutSection(sessions: Array(sessions.prefix(8)))

                NellCoachSuggestionCard(
                    title: "What this progress means",
                    message: "These figures summarize saved workouts only. Nell does not infer readiness, recovery, or health status from missing data."
                )
            }
        }
        .refreshCalendarDate($reference)
        .navigationTitle("Progress")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func comparisonText(_ difference: Int) -> String {
        switch difference {
        case 1...:
            return "+\(difference) workout\(difference == 1 ? "" : "s") versus last week"
        case ..<0:
            let magnitude = abs(difference)
            return "\(magnitude) fewer workout\(magnitude == 1 ? "" : "s") than last week"
        default:
            return "Same number of workouts as last week"
        }
    }
}

private struct ProgressHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Progress")
                .font(Theme.FontToken.largeScreenTitle)
                .foregroundStyle(NellPalette.textPrimary)

            Text("A factual view of the workouts recorded on this device.")
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }
}

private struct WeeklySummarySection: View {
    let summary: NellWorkoutSummary
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let comparisonText: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(title: "This Week", subtitle: comparisonText)

            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible()), GridItem(.flexible())],
                spacing: Theme.Spacing.sm
            ) {
                NellMetricTile(
                    title: "Workouts",
                    value: "\(summary.count)",
                    detail: "Completed or manually logged",
                    systemImage: "checkmark.circle",
                    tint: NellPalette.primary
                )

                NellMetricTile(
                    title: "Duration",
                    value: summary.durationLabel,
                    detail: summary.durationCoverage,
                    systemImage: "clock",
                    tint: NellPalette.nutrition
                )

                NellMetricTile(
                    title: "Included sets",
                    value: "\(summary.sets.included)",
                    detail: summary.sets.breakdown,
                    systemImage: "list.number",
                    tint: NellPalette.training
                )

                NellMetricTile(
                    title: "Volume",
                    value: summary.sets.volumeLabel,
                    detail: summary.sets.coverage,
                    systemImage: "scalemass",
                    tint: NellPalette.amber
                )
            }
        }
    }
}

private struct ActivityTrendSection: View {
    let days: [NellWorkoutDay]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(title: "Last 7 Days", subtitle: "Number of recorded workouts per day")
            NellCard {
                NellMiniBarChart(days: days)
            }
        }
    }
}

private struct RecentWorkoutSection: View {
    let sessions: [WorkoutSession]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(title: "Recent Workouts")

            NellCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(sessions.enumerated()), id: \.offset) { index, session in
                        RecentWorkoutRow(session: session)
                            .padding(.horizontal, Theme.Spacing.md)
                            .padding(.vertical, Theme.Spacing.sm)

                        if index < sessions.count - 1 {
                            Divider().padding(.leading, Theme.Spacing.md)
                        }
                    }
                }
            }
        }
    }
}

private struct RecentWorkoutRow: View {
    let session: WorkoutSession

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "figure.strengthtraining.traditional")
                .foregroundStyle(NellPalette.training)
                .frame(width: 36, height: 36)
                .background(NellPalette.training.opacity(0.10), in: Circle())

            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(session.type)
                    .font(Theme.FontToken.cardTitle)
                    .foregroundStyle(NellPalette.textPrimary)

                Text(detailText)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }

            Spacer(minLength: Theme.Spacing.xs)

            Text(session.date, format: .dateTime.month(.abbreviated).day())
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    private var detailText: String {
        let summary = NellWorkoutSummary([session])
        var parts = [summary.sets.breakdown]
        if let duration = summary.duration { parts.append("\(duration) min") }
        if let effort = NellWorkoutSummary.effort(session) {
            parts.append("effort \(effort)/10")
        }
        return parts.joined(separator: " · ")
    }
}

#Preview {
    NavigationStack { NellProgressView() }
        .modelContainer(PersistenceController.preview.container)
}
