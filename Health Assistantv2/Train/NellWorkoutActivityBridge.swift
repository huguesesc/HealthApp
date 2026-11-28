import ActivityKit
import SwiftData
import SwiftUI

struct NellWorkoutActivityProjection: Equatable {
    let sessionID: UUID
    let state: NellWorkoutActivityAttributes.ContentState

    static func make(session: ActiveWorkoutSession, revealNames: Bool, now: Date = .now) -> Self? {
        guard session.status == .inProgress || session.status == .paused else { return nil }
        let paused = session.status == .paused
        let step = session.currentStep
        let setCount = step?.type.supportsSets == true ? step?.plannedSetCount : nil
        let setIndex = setCount.flatMap { count in step.map { min($0.completedSets + 1, count) } }
        // Anchor is stable across UI refreshes. The system renders the elapsed
        // timer itself, without once-per-second ActivityKit updates.
        let anchor = paused ? nil : session.activeSegmentStartedAt?.addingTimeInterval(-Double(max(0, session.accumulatedActiveSeconds)))
        let state = NellWorkoutActivityAttributes.ContentState(
            title: revealNames ? String(session.titleSnapshot.prefix(80)) : nil,
            exercise: revealNames ? step.map { String($0.title.prefix(80)) } : nil,
            stepIndex: session.currentStepIndex + 1,
            stepCount: session.orderedSteps.count,
            resolvedStepCount: session.orderedSteps.filter { $0.status == .completed || $0.status == .skipped }.count,
            setIndex: setIndex, setCount: setCount,
            paused: paused, elapsedAnchor: anchor,
            elapsedSeconds: anchor == nil ? session.elapsedSeconds(at: now) : 0,
            restEnd: paused ? nil : session.restEndsAt,
            pausedRestSeconds: paused && session.restStartedAt != nil ? session.remainingRestSeconds(at: now) : nil
        )
        return Self(sessionID: session.id, state: state)
    }
}

/// Serial reconciler: a newer request supersedes the desired state while an
/// earlier async ActivityKit operation is completing. No detached database work.
@MainActor
final class NellWorkoutActivityCoordinator {
    static let shared = NellWorkoutActivityCoordinator()
    private var desired: NellWorkoutActivityProjection?
    private var mayStart = false
    private var revision = 0
    private var worker: Task<Void, Never>?

    func reconcile(_ projection: NellWorkoutActivityProjection?, mayStart: Bool) {
        desired = projection
        self.mayStart = mayStart
        revision += 1
        guard worker == nil else { return }
        worker = Task { @MainActor in
            while true {
                let version = revision
                await apply(desired, mayStart: self.mayStart)
                if version == revision { break }
            }
            worker = nil
        }
    }

    private func apply(_ projection: NellWorkoutActivityProjection?, mayStart: Bool) async {
        let allowed = ActivityAuthorizationInfo().areActivitiesEnabled
        let target = allowed ? projection : nil
        var matching: Activity<NellWorkoutActivityAttributes>?
        for activity in Activity<NellWorkoutActivityAttributes>.activities {
            if activity.attributes.sessionID == target?.sessionID,
               activity.activityState == .active || activity.activityState == .stale,
               matching == nil {
                matching = activity
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        guard let target else { return }
        let content = ActivityContent(state: target.state, staleDate: .now.addingTimeInterval(8 * 3600))
        if let matching {
            if matching.content.state != target.state { await matching.update(content) }
        } else if mayStart && revision > 0 && desired == target {
            do {
                _ = try Activity.request(attributes: NellWorkoutActivityAttributes(sessionID: target.sessionID), content: content, pushType: nil)
            } catch {
                // Unsupported devices, disabled system permissions and ActivityKit
                // limits never block the active workout.
            }
        }
    }
}

struct NellWorkoutActivityBridge: ViewModifier {
    let onboardingComplete: Bool
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("nell.workout.liveActivity.enabled") private var enabled = false
    @AppStorage("nell.workout.liveActivity.revealNames") private var revealNames = false
    @Query(sort: \ActiveWorkoutSession.updatedAt, order: .reverse) private var sessions: [ActiveWorkoutSession]

    private var projection: NellWorkoutActivityProjection? {
        guard onboardingComplete, enabled,
              let session = sessions.first(where: { $0.status == .inProgress || $0.status == .paused }) else { return nil }
        return NellWorkoutActivityProjection.make(session: session, revealNames: revealNames)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: projection, initial: true) { sync() }
            .onChange(of: scenePhase) { sync() }
    }

    private func sync() {
        #if DEBUG
        if NellScreenshotDemo.isActive { return }
        #endif
        NellWorkoutActivityCoordinator.shared.reconcile(projection, mayStart: scenePhase == .active)
    }
}

struct NellWorkoutActivitySettingsView: View {
    @AppStorage("nell.workout.liveActivity.enabled") private var enabled = false
    @AppStorage("nell.workout.liveActivity.revealNames") private var revealNames = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NellScreen {
            NellSectionHeader(title: "Lock Screen", subtitle: "Keep workout progress and rest timers within reach.")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Toggle("Show Live Activities", isOn: $enabled)
                        .accessibilityIdentifier("liveActivity.enabled")
                    if enabled {
                        Toggle("Show workout and exercise names", isOn: $revealNames)
                            .accessibilityIdentifier("liveActivity.names")
                    }
                    Text("By default, only generic workout progress and timers appear. The exact workout name is optional. No cycle, food or body-measurement information is included.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                    if !ActivityAuthorizationInfo().areActivitiesEnabled {
                        Text("Live Activities are currently unavailable or disabled in iPhone Settings.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }
            NellSectionHeader(title: "Live Activity preview", subtitle: "Illustrative values, using the same view as the Lock Screen.")
            NellCard(padding: 0) {
                NellWorkoutActivityCard(state: .init(
                    title: revealNames ? "Full-body strength" : nil,
                    exercise: revealNames ? "Goblet squat" : nil,
                    stepIndex: 3, stepCount: 6, resolvedStepCount: 2, setIndex: 2, setCount: 3,
                    paused: true, elapsedAnchor: nil, elapsedSeconds: 840,
                    restEnd: nil, pausedRestSeconds: 48
                ))
                .accessibilityIdentifier("liveActivity.preview")
            }
            NellSectionHeader(title: "Add a shortcut widget")
            NellCard {
                Text("Touch and hold the Lock Screen, choose Customize, tap the widget area and add Nell workout. The shortcut opens training or resumes the most recent active workout.")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
        .navigationTitle("Live Activities")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}
