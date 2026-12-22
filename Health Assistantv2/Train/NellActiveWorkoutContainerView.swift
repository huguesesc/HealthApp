import SwiftData
import SwiftUI

/// Nell entry point for active workouts. The durable execution screen remains the
/// source of truth for timers, persistence and exactly-once workout conversion.
struct NellActiveWorkoutContainerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nellWorkoutFocus) private var workoutFocus

    @Bindable var session: ActiveWorkoutSession

    /// Optional catalogue media for the current step. Defaults keep every
    /// existing call site compiling; injection enables preview/test control.
    private let catalogue: any ExerciseCatalogRepositoryProviding
    private let mediaResolver: any ExerciseMediaResolving

    @State private var resolvedMediaDefinition: ExerciseDefinition?
    @State private var resolvedMediaStepID: UUID?

    init(
        session: ActiveWorkoutSession,
        catalogue: any ExerciseCatalogRepositoryProviding = BundledExerciseCatalogRepository(),
        mediaResolver: any ExerciseMediaResolving = ExerciseCatalogDetailView
            .productionMediaResolver()
    ) {
        self.session = session
        self.catalogue = catalogue
        self.mediaResolver = mediaResolver
    }

    /// The completion presentation must follow the persisted session lifecycle,
    /// not merely the fact that every step has been resolved. Until the user
    /// confirms effort/notes and saves, ActiveWorkoutView must remain available.
    private var isComplete: Bool {
        session.hasSavedWorkout
    }

    var body: some View {
        ZStack {
            ActiveWorkoutView(session: session, movementGuide: currentMovementGuide)
                .accessibilityHidden(isComplete)

            if isComplete {
                completionOverlay
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .background(Theme.GradientToken.screen)
        .animation(reduceMotion ? nil : .easeInOut(duration: Theme.Motion.tabTransition), value: isComplete)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { workoutFocus.wrappedValue = true }
        .onDisappear { workoutFocus.wrappedValue = false }
    }

    /// The illustration belongs inside the execution scroll, not in a second
    /// pinned header competing with the timer and current-set controls.
    private var currentMovementGuide: AnyView? {
        guard let step = session.currentStep,
              session.status == .inProgress || session.status == .paused else { return nil }
        return AnyView(motionGuide(for: step))
    }

    private func motionGuide(for step: ActiveWorkoutStep) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Spacing.md) {
                mediaOrMotion(for: step)
                    .frame(width: 124, height: 94)
                movementGuideCaption(for: step)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                movementGuideCaption(for: step)
                mediaOrMotion(for: step)
                    .frame(maxWidth: .infinity)
                    .frame(height: 110)
            }
        }
        .padding(.horizontal, Theme.Spacing.xs)
        .accessibilityElement(children: .contain)
        .task(id: step.id) {
            await resolveMediaDefinition(for: step)
        }
    }

    private func movementGuideCaption(for step: ActiveWorkoutStep) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Movement guide")
                .font(Theme.FontToken.eyebrow)
                .tracking(0.4)
                .foregroundStyle(NellPalette.primary)
            Text(step.title)
                .font(Theme.FontToken.cardTitle)
                .foregroundStyle(NellPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(hasRealMedia(for: step) ? "Catalogue illustration" : "General movement illustration")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
            if resolvedMediaStepID == step.id, let definition = resolvedMediaDefinition {
                NavigationLink {
                    ExerciseCatalogDetailView(definition: definition, mediaResolver: mediaResolver)
                } label: {
                    Label("View movement", systemImage: "play.circle")
                        .font(Theme.FontToken.secondaryBody.weight(.semibold))
                        .frame(minHeight: NellLayout.minimumTouchTarget)
                }
                .accessibilityIdentifier("active.movement.detail")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Fallback chain: real catalogue media when the step carries a stable ID
    /// that resolves to an illustrated definition; otherwise the existing
    /// generated vector illustration. Written instructions stay primary.
    @ViewBuilder
    private func mediaOrMotion(for step: ActiveWorkoutStep) -> some View {
        if resolvedMediaStepID == step.id,
           let media = resolvedMediaDefinition?.media, media.isEmpty == false {
            ExerciseMediaView(
                media: media,
                fallbackTitle: step.title,
                presentation: .compact,
                resolver: mediaResolver
            )
        } else {
            WorkoutMotionView(
                references: [step.exerciseIDSnapshot, step.title].compactMap { $0 },
                fallbackTitle: step.title,
                type: step.type,
                presentation: .pair,
                showsLabels: false
            )
        }
    }

    private func hasRealMedia(for step: ActiveWorkoutStep) -> Bool {
        resolvedMediaStepID == step.id && resolvedMediaDefinition?.media?.isEmpty == false
    }

    private func resolveMediaDefinition(for step: ActiveWorkoutStep) async {
        resolvedMediaStepID = nil
        resolvedMediaDefinition = nil
        let reference = step.exerciseIDSnapshot ?? step.title
        let definition = await catalogue.resolve(reference: reference)
        guard !Task.isCancelled, session.currentStep?.id == step.id else { return }
        resolvedMediaDefinition = definition
        resolvedMediaStepID = step.id
    }

    private var completionOverlay: some View {
        ZStack {
            NellAtmosphere()

            ScrollView {
                VStack(spacing: NellLayout.sectionSpacing) {
                    NellPortrait(pose: .celebrating, size: 148)

                    VStack(spacing: Theme.Spacing.xs) {
                        Text(session.isPlanResolved ? "Workout saved" : "Partial workout saved")
                            .font(Theme.FontToken.largeScreenTitle)
                            .foregroundStyle(NellPalette.textPrimary)

                        Text(session.titleSnapshot)
                            .font(Theme.FontToken.sectionTitle)
                            .foregroundStyle(NellPalette.textSecondary)
                            .multilineTextAlignment(.center)
                    }

                    NellCard {
                        VStack(spacing: Theme.Spacing.md) {
                            completionMetric(
                                title: "Duration",
                                value: elapsedLabel(session.elapsedSeconds()),
                                symbol: "clock"
                            )

                            Divider()

                            completionMetric(
                                title: "Movements completed",
                                value: "\(session.steps.filter { $0.status == .completed }.count) of \(session.steps.count)",
                                symbol: "checkmark.circle.fill"
                            )
                        }
                    }

                    Text("Your workout is saved locally and will appear in Progress.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                        .multilineTextAlignment(.center)

                    Button("Done", action: dismiss.callAsFunction)
                        .buttonStyle(.nellPrimary)
                }
                .padding(NellLayout.screenPadding)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func completionMetric(title: String, value: String, symbol: String) -> some View {
        NellAdaptiveRow {
            Label(title, systemImage: symbol)
                .font(Theme.FontToken.body)
                .foregroundStyle(NellPalette.textSecondary)
            Spacer()
            Text(value)
                .font(Theme.FontToken.sectionTitle)
                .foregroundStyle(NellPalette.textPrimary)
                .monospacedDigit()
        }
    }

    private func elapsedLabel(_ seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// Starts a durable session or resumes the unfinished execution for the same plan.
struct NellActiveWorkoutLauncherView: View {
    @Environment(\.modelContext) private var modelContext
    let plan: WorkoutPlan

    @State private var session: ActiveWorkoutSession?
    @State private var errorMessage: String?

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }

    var body: some View {
        Group {
            if let session {
                NellActiveWorkoutContainerView(session: session)
            } else if let errorMessage {
                VStack {
                    NellErrorState(title: "Cannot start workout", message: errorMessage)
                    Button("Try again") { prepare() }
                }
                .padding(NellLayout.screenPadding)
            } else {
                VStack(spacing: Theme.Spacing.md) {
                    NellThinkingIndicator(label: "Preparing workout…")
                    Text("Nell is creating a durable copy of the plan so later edits cannot rewrite this session.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(NellLayout.screenPadding)
                .task { prepare() }
            }
        }
        .background(Theme.GradientToken.screen)
    }

    private func prepare() {
        do {
            session = try repo.launchActiveWorkout(from: plan)
            if session == nil {
                errorMessage = "Add at least one step to this plan before starting it."
            }
        } catch {
            errorMessage = WorkoutSaveFailure(error).message
        }
    }
}
