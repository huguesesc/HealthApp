import SwiftData
import SwiftUI

struct NellTrainHomeView: View {
    @Query(sort: \WorkoutPlan.updatedAt, order: .reverse) private var plans: [WorkoutPlan]
    @Query(sort: \ActiveWorkoutSession.updatedAt, order: .reverse) private var activeSessions: [ActiveWorkoutSession]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workoutHistory: [WorkoutSession]
    @Query(sort: \MovementFeedbackEntry.createdAt, order: .reverse) private var feedback: [MovementFeedbackEntry]

    @State private var reference = Date.now
    @State private var showingPlanManager = false

    var body: some View {
        NellScreen {
            NellCompanionStage(pose: .energized, size: 110, tint: NellPalette.training) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Train")
                        .font(Theme.FontToken.largeScreenTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text("Plans, workouts and movement feedback")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }

            if let session = resumableSession {
                activeSessionCard(session)
            } else if let plan = activePlans.first(where: { !$0.orderedSteps.isEmpty }) {
                nextPlanCard(plan)
            } else {
                NellEmptyState(
                    title: activePlans.isEmpty ? "No active workout plan" : "No plan ready to start",
                    message: activePlans.isEmpty
                        ? "Create one manually or ask Nell to draft a plan for review."
                        : "Add movements to a saved plan before starting a workout.",
                    systemImage: "list.clipboard",
                    actionTitle: "Open plan manager",
                    action: { showingPlanManager = true }
                )
            }

            catalogueShortcut
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                planSection
            }
            recentProgress
            NavigationLink {
                NellPDFReportView(kind: .training)
            } label: {
                Label("Workout PDF report", systemImage: "doc.richtext")
            }
            .buttonStyle(.nellSecondary)
            .accessibilityIdentifier("train.report")
            trainingTools
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NellSettingsLogoButton()
            }
        }
        .refreshCalendarDate($reference)
        .sheet(isPresented: $showingPlanManager) {
            NavigationStack { WorkoutPlansView() }
        }
    }

    private func activeSessionCard(_ session: ActiveWorkoutSession) -> some View {
        NavigationLink {
            NellActiveWorkoutContainerView(session: session)
        } label: {
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    NellAdaptiveRow {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            NellStatusChip(
                                title: session.status.displayName,
                                tone: session.status == .paused ? .attention : .positive,
                                symbol: session.status == .paused ? "pause.fill" : "play.fill"
                            )
                            Text(session.titleSnapshot)
                                .font(Theme.FontToken.navigationTitle)
                                .foregroundStyle(NellPalette.textPrimary)
                            Text(session.currentStep?.title ?? "Ready to finish")
                                .font(Theme.FontToken.secondaryBody)
                                .foregroundStyle(NellPalette.textSecondary)
                            Text("Saved progress · \(elapsedLabel(session.elapsedSeconds()))")
                                .font(Theme.FontToken.caption.monospacedDigit())
                                .foregroundStyle(NellPalette.textTertiary)
                        }
                        Spacer(minLength: 0)
                        VStack(spacing: Theme.Spacing.xs) {
                            NellWorkoutProgressBadge(session: session)
                            Text("\(Int(session.progressFraction * 100))%")
                                .font(Theme.FontToken.cardTitle.monospacedDigit())
                                .foregroundStyle(NellPalette.primary)
                        }
                    }

                    Label("Continue Workout", systemImage: "play.fill")
                        .font(Theme.FontToken.button)
                        .foregroundStyle(NellPalette.onPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.sm)
                        .frame(minHeight: NellLayout.primaryButtonHeight)
                        .background(Theme.GradientToken.primary(), in: Capsule())
                        .padding(4)
                        .nellGlassPill(interactive: true)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func nextPlanCard(_ plan: WorkoutPlan) -> some View {
        NellFeaturedCard(tint: NellPalette.primary) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text("Recent plan")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.primary)
                        Text(plan.title)
                            .font(Theme.FontToken.navigationTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                    }
                    Spacer()
                    WorkoutMotionView(
                        references: plan.illustrationReferences,
                        fallbackTitle: plan.title,
                        presentation: .compact
                    )
                    .frame(width: 72)
                }

                Text(planSummary(plan))
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)

                NavigationLink {
                    NellActiveWorkoutLauncherView(plan: plan)
                } label: {
                    Label("Start Workout", systemImage: "play.fill")
                }
                .buttonStyle(.nellPrimary)
            }
        }
    }

    @ViewBuilder
    private var planSection: some View {
        NellSectionHeader(title: "Your Plans")

        if activePlans.isEmpty {
            NavigationLink { NellWorkoutPlansView() } label: {
                NellCard {
                    HStack {
                        Label("Create or review plans", systemImage: "plus.circle")
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(NellPalette.textTertiary)
                    }
                }
            }
            .buttonStyle(.plain)
        } else {
            NellCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(activePlans.prefix(3).enumerated()), id: \.offset) { index, plan in
                        NavigationLink { NellWorkoutPlanDetailView(plan: plan) } label: {
                            HStack(spacing: Theme.Spacing.sm) {
                                WorkoutMotionView(
                                    references: plan.illustrationReferences,
                                    fallbackTitle: plan.title,
                                    presentation: .compact
                                )
                                .frame(width: 58)

                                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                    Text(plan.title)
                                        .font(Theme.FontToken.cardTitle)
                                        .foregroundStyle(NellPalette.textPrimary)
                                    Text(planSummary(plan))
                                        .font(Theme.FontToken.caption)
                                        .foregroundStyle(NellPalette.textSecondary)
                                }

                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(NellPalette.textTertiary)
                            }
                            .padding(Theme.Spacing.md)
                        }
                        .buttonStyle(.plain)

                        if index < min(activePlans.count, 3) - 1 {
                            Divider().padding(.leading, 74)
                        }
                    }

                    Divider()

                    NavigationLink { NellWorkoutPlansView() } label: {
                        HStack {
                            Text("See all plans")
                                .font(Theme.FontToken.button)
                                .foregroundStyle(NellPalette.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(NellPalette.primary)
                        }
                        .padding(Theme.Spacing.md)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var catalogueShortcut: some View {
        NellCard(padding: 0) {
            toolLink(
                "Exercise catalogue",
                detail: "Browse movements and instructions.",
                symbol: "books.vertical.fill",
                tint: NellPalette.primary
            ) { ExerciseCatalogView() }
            .accessibilityIdentifier("train.catalogue")
        }
    }

    private var trainingTools: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(title: "Training Tools")
            NellCard(padding: 0) {
                VStack(spacing: 0) {
                    toolLink(
                        "Start or continue workout",
                        detail: "Choose a plan or resume a saved session.",
                        symbol: "figure.run.circle.fill",
                        tint: NellPalette.training
                    ) { NellWorkoutStartView() }
                    Divider().padding(.leading, 56)
                    toolLink(
                        "Workout history",
                        detail: "Completed manual and active sessions.",
                        symbol: "clock.arrow.circlepath",
                        tint: NellPalette.primary
                    ) { WorkoutLogView() }

                    Divider().padding(.leading, 56)
                    toolLink(
                        "Movement feedback",
                        detail: feedback.isEmpty
                            ? "No adjustments recorded yet."
                            : "\(feedback.count) user-reported adjustment(s).",
                        symbol: "slider.horizontal.3",
                        tint: NellPalette.amber
                    ) { MovementFeedbackHistoryView() }
                }
            }
        }
    }

    private var recentProgress: some View {
        let summary = NellWorkoutSummary(NellProgressCalculation.week(workoutHistory,
            containing: reference, calendar: .current))
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(title: "Recent Progress")
            NellMetricRow {
                NellMetricTile(
                    title: "Workouts",
                    value: "\(summary.count)",
                    detail: "Logged workouts this week",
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
            }

            NavigationLink { NellProgressView() } label: {
                NellCard {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .foregroundStyle(NellPalette.primary)
                        Text("View full progress")
                            .font(Theme.FontToken.button)
                            .foregroundStyle(NellPalette.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(NellPalette.textTertiary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func toolLink<Destination: View>(
        _ title: String,
        detail: String,
        symbol: String,
        tint: Color,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink { destination() } label: {
            HStack(spacing: Theme.Spacing.sm) {
                NellIconBadge(symbol: symbol, tint: tint)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(title)
                        .font(Theme.FontToken.cardTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                    Text(detail)
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(NellPalette.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Theme.Spacing.md)
            .frame(minHeight: NellLayout.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var activePlans: [WorkoutPlan] {
        plans.filter { !$0.isArchived }
    }

    private var resumableSession: ActiveWorkoutSession? {
        ActiveWorkoutSession.resumeOrder(activeSessions).first
    }

    private func planSummary(_ plan: WorkoutPlan) -> String {
        var parts = ["\(plan.orderedSteps.count) movements"]
        if let minutes = plan.estimatedDurationMinutes { parts.append("\(minutes) min") }
        if let target = plan.targetEffort { parts.append("effort \(target)/10") }
        return parts.joined(separator: " · ")
    }

    private func elapsedLabel(_ seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// Keep the movement description available to VoiceOver. Both hosts already
/// announce the numeric progress alongside the illustration.
struct NellWorkoutProgressBadge: View {
    let session: ActiveWorkoutSession

    var body: some View {
        ZStack {
            NellProgressRing(progress: session.progressFraction, lineWidth: 6)
                .accessibilityHidden(true)
            WorkoutMotionView(
                references: session.currentStepIllustrationReferences,
                fallbackTitle: session.currentStep?.title ?? session.titleSnapshot,
                type: session.currentStep?.type,
                presentation: .compact
            )
            .scaleEffect(0.76)
        }
        .frame(width: 78, height: 78)
    }
}

#Preview {
    NavigationStack { NellTrainHomeView() }
        .modelContainer(PersistenceController.preview.container)
}
