import Foundation
import SwiftUI

/// Shared by WidgetKit and Nell's in-app preview, so the preview is rendered
/// from the same view as the real Lock Screen Live Activity.
struct NellWorkoutActivityCard: View {
    let state: NellWorkoutActivityAttributes.ContentState
    var isStale = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Nell", systemImage: "figure.strengthtraining.traditional")
                    .font(.headline)
                    .foregroundStyle(scheme == .dark ? Color(red: 0.56, green: 0.70, blue: 0.61) : Color(red: 0.18, green: 0.36, blue: 0.28))
                Spacer()
                Text(state.paused ? "Paused" : "Workout in progress")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.exercise ?? (state.stepIndex > state.stepCount ? "Ready to finish" : "Current workout"))
                        .font(.headline)
                        .lineLimit(2)
                    if let title = state.title, title != state.exercise {
                        Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text("Step \(min(state.stepIndex, state.stepCount)) of \(state.stepCount)")
                        .font(.caption).foregroundStyle(.secondary)
                    if let index = state.setIndex, let count = state.setCount {
                        Text("Set \(index) of \(count)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    NellWorkoutActivityTimer(state: state, isStale: isStale)
                        .font(.title2.weight(.semibold).monospacedDigit())
                    Text(timerCaption)
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            ProgressView(value: Double(max(0, min(state.resolvedStepCount, state.stepCount))), total: Double(max(state.stepCount, 1)))
                .tint(scheme == .dark ? Color(red: 0.56, green: 0.70, blue: 0.61) : Color(red: 0.18, green: 0.36, blue: 0.28))
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }

    private var timerCaption: String {
        switch state.restPhase(at: .now, isStale: isStale) {
        case .inactive: return "Elapsed"
        case .countingDown: return "Rest remaining"
        case .paused: return "Rest paused"
        case .expired: return "Rest complete"
        }
    }
}

struct NellWorkoutActivityTimer: View {
    let state: NellWorkoutActivityAttributes.ContentState
    var isStale = false

    var body: some View {
        switch state.restPhase(at: .now, isStale: isStale) {
        case .expired:
            Image(systemName: "checkmark.circle.fill")
                .accessibilityLabel("Rest complete")
        case .paused(let rest):
            Text(clock(rest))
        case .countingDown(let end):
            Text(timerInterval: min(.now, end)...end, countsDown: true)
        case .inactive:
            if let anchor = state.elapsedAnchor {
                Text(anchor, style: .timer)
            } else {
                Text(clock(state.elapsedSeconds))
            }
        }
    }

    private func clock(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds % 3600 / 60, seconds % 60) }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
