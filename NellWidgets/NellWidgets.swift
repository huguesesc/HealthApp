import ActivityKit
import SwiftUI
import WidgetKit

private struct NellLaunchEntry: TimelineEntry { let date: Date }

private struct NellLaunchProvider: TimelineProvider {
    func placeholder(in context: Context) -> NellLaunchEntry { NellLaunchEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (NellLaunchEntry) -> Void) {
        completion(NellLaunchEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NellLaunchEntry>) -> Void) {
        completion(Timeline(entries: [NellLaunchEntry(date: .now)], policy: .never))
    }
}

struct NellWorkoutShortcut: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nell.workout.shortcut", provider: NellLaunchProvider()) { _ in
            NellShortcutContent()
                .widgetURL(NellWorkoutLink.url)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Nell workout")
        .description("Open training or resume an active workout.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .systemSmall])
    }
}

private struct NellShortcutContent: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "figure.strengthtraining.traditional").font(.title2)
            }
            .accessibilityLabel("Open Nell workout")
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label("Nell", systemImage: "dumbbell").font(.headline)
                Text("Open training").font(.caption)
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "dumbbell").font(.largeTitle)
                Text("Nell").font(.headline)
                Text("Open training").font(.caption)
            }
        }
    }
}

struct NellWorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NellWorkoutActivityAttributes.self) { context in
            NellWorkoutActivityCard(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color(.systemBackground))
                .widgetURL(NellWorkoutLink.url(for: context.attributes.sessionID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Nell", systemImage: "dumbbell").font(.caption)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    NellWorkoutActivityTimer(state: context.state, isStale: context.isStale)
                        .font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.restPhase(at: .now, isStale: context.isStale) == .expired {
                        Text("Rest complete").font(.caption)
                    }
                    Text(context.state.exercise ?? (context.state.paused ? "Workout paused" : "Workout in progress"))
                        .font(.headline).lineLimit(1)
                    Text("Step \(min(context.state.stepIndex, context.state.stepCount)) of \(context.state.stepCount)")
                        .font(.caption)
                }
            } compactLeading: {
                Image(systemName: "dumbbell").foregroundStyle(.green)
            } compactTrailing: {
                NellWorkoutActivityTimer(state: context.state, isStale: context.isStale)
                    .font(.caption2.monospacedDigit())
                    .frame(maxWidth: 56)
            } minimal: {
                Image(systemName: "dumbbell")
            }
            .widgetURL(NellWorkoutLink.url(for: context.attributes.sessionID))
            .keylineTint(.green)
        }
    }
}

@main
struct NellWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NellWorkoutShortcut()
        NellWorkoutLiveActivity()
    }
}
