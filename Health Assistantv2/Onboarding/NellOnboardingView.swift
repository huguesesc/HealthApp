import SwiftData
import SwiftUI

struct NellOnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let mode: NellOnboardingMode

    @State private var session: NellOnboardingSession?
    @State private var draft = NellOnboardingDraft()
    @State private var review: NellOnboardingChanges?
    @State private var step = 0
    @State private var message: String?
    @State private var needsReload = false

    private let finalStep = 5
    private var synchronizer: NellOnboardingProfileSynchronizer {
        NellOnboardingProfileSynchronizer(context: modelContext)
    }

    var body: some View {
        VStack(spacing: 0) {
            onboardingProgress
            if let session {
                if let review {
                    reviewPage(review)
                } else {
                    pages(session)
                }
            } else {
                Spacer()
            }

            if let message {
                Text(message)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.destructive)
                    .padding(.horizontal, NellLayout.screenPadding)
            }
            if session == nil || needsReload {
                Button(needsReload ? "Discard draft and reload" : "Retry loading", action: load)
                    .buttonStyle(.nellPrimary)
                    .padding(NellLayout.screenPadding)
            } else {
                onboardingControls
            }
        }
        .background(Theme.GradientToken.screen.ignoresSafeArea())
        .interactiveDismissDisabled()
        .onAppear { if session == nil { load() } }
    }

    private func pages(_ session: NellOnboardingSession) -> some View {
        TabView(selection: $step) {
            WelcomeOnboardingPage()
                .tag(0)

            GoalsOnboardingPage(selectedGoals: $draft.goals, currentGoal: session.goalSummary)
                .tag(1)

            TrainingOnboardingPage(displayName: $draft.displayName, trainingContext: $draft.trainingContext)
                .tag(2)

            OnboardingPageContainer {
                NellPersonalHealthFields(draft: $draft.personalHealth, showCycleForEveryone: false)
            }
            .tag(3)

            MovementOnboardingPage(notes: $draft.movementNotes, currentTitle: session.movementTitle)
                .tag(4)

            IntegrationsOnboardingPage()
                .tag(5)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .animation(.easeInOut(duration: Theme.Motion.tabTransition), value: step)
    }

    private func reviewPage(_ changes: NellOnboardingChanges) -> some View {
        OnboardingPageContainer {
            VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
                OnboardingTitle(title: "Review changes", subtitle: "Only the details shown here will change.")
                ForEach(changes.rows) { row in
                    NellCard {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text(row.label).font(Theme.FontToken.cardTitle)
                            Text("Current: \(row.previous)").foregroundStyle(NellPalette.textSecondary)
                            Text("New: \(row.proposed)")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var onboardingProgress: some View {
        VStack(spacing: Theme.Spacing.xs) {
            HStack {
                if mode == .replay {
                    Button("Cancel", role: .cancel) { dismiss() }
                } else {
                    Text("Set up Nell")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
                Spacer()
                Text("\(step + 1) of \(finalStep + 1)")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textTertiary)
            }

            ProgressView(value: Double(step + 1), total: Double(finalStep + 1))
                .tint(NellPalette.primary)
                .accessibilityLabel("Onboarding progress")
        }
        .padding(.horizontal, NellLayout.screenPadding)
        .padding(.top, Theme.Spacing.sm)
    }

    private var actionTitle: String {
        if review != nil { return "Save changes" }
        guard step == finalStep else { return "Continue" }
        if session?.changes(to: draft).requiresReview == true { return "Review changes" }
        return mode == .initial ? "Start using Nell" : "Done"
    }

    private var onboardingControls: some View {
        HStack(spacing: Theme.Spacing.sm) {
            if step > 0 {
                Button("Back") {
                    message = nil
                    if review != nil { review = nil } else { step -= 1 }
                }
                .buttonStyle(.nellSecondary)
            }

            Button(actionTitle, action: continueOnboarding)
                .buttonStyle(.nellPrimary)
                .disabled((step == 3 || step == finalStep) && !draft.personalHealth.isValid &&
                          draft.personalHealth != session?.draft.personalHealth)
        }
        .padding(NellLayout.screenPadding)
        .background(NellPalette.surface)
        .overlay(alignment: .top) { Divider() }
    }

    private func load() {
        do {
            let loaded = try synchronizer.load(mode)
            session = loaded
            draft = loaded.draft
            review = nil
            step = 0
            needsReload = false
            message = nil
        } catch {
            message = (error as? NellOnboardingError)?.errorDescription
                ?? "Could not read your profile. No changes were made."
        }
    }

    private func continueOnboarding() {
        guard let session else { return }
        guard step == finalStep else {
            step += 1
            return
        }
        let changes = review ?? session.changes(to: draft)
        if changes.requiresReview && review == nil {
            review = changes
            return
        }
        do {
            try synchronizer.synchronize(changes, approved: review != nil)
            if mode == .replay { dismiss() }
        } catch let failure as NellOnboardingError {
            needsReload = failure == .staleDraft
            message = failure.errorDescription
        } catch {
            message = "Could not save your profile. Your draft is still here. Please try again."
        }
    }
}

private struct WelcomeOnboardingPage: View {
    var body: some View {
        OnboardingPageContainer {
            VStack(spacing: NellLayout.sectionSpacing) {
                NellBrandLockup(showsDescriptor: true)

                NellMascotView(pose: .wave)
                    .frame(width: 184, height: 184)

                VStack(spacing: Theme.Spacing.sm) {
                    Text("Health guidance that starts with your context")
                        .font(Theme.FontToken.largeScreenTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                        .multilineTextAlignment(.center)

                    Text("Nell brings your training, nutrition, check-ins and optional Apple Health summaries into one calm daily companion.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                        .multilineTextAlignment(.center)
                }

                Label("You can use Nell without connecting external services.", systemImage: "lock.shield")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
    }
}

private struct GoalsOnboardingPage: View {
    @Binding var selectedGoals: Set<NellOnboardingGoal>
    let currentGoal: String?

    var body: some View {
        OnboardingPageContainer {
            VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
                OnboardingTitle(
                    title: "What would you like help with?",
                    subtitle: "Choose what you want to focus on. You can also leave your goals unchanged."
                )

                if let currentGoal {
                    Text("Current goal: \(currentGoal)")
                        .font(Theme.FontToken.secondaryBody)
                }

                VStack(spacing: Theme.Spacing.sm) {
                    ForEach(NellOnboardingGoal.allCases) { goal in
                        Button {
                            toggle(goal)
                        } label: {
                            HStack(spacing: Theme.Spacing.md) {
                                Image(systemName: goal.symbol)
                                    .font(.title3)
                                    .foregroundStyle(NellPalette.primary)
                                    .frame(width: 34)

                                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                    Text(goal.title)
                                        .font(Theme.FontToken.cardTitle)
                                        .foregroundStyle(NellPalette.textPrimary)
                                    Text(goal.detail)
                                        .font(Theme.FontToken.caption)
                                        .foregroundStyle(NellPalette.textSecondary)
                                }

                                Spacer()

                                Image(systemName: selectedGoals.contains(goal) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedGoals.contains(goal) ? NellPalette.primary : NellPalette.textTertiary)
                            }
                            .padding(Theme.Spacing.md)
                            .background(
                                selectedGoals.contains(goal) ? NellPalette.primary.opacity(0.10) : NellPalette.surface,
                                in: RoundedRectangle(cornerRadius: NellLayout.cardRadius, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: NellLayout.cardRadius, style: .continuous)
                                    .stroke(
                                        selectedGoals.contains(goal) ? NellPalette.primary : NellPalette.border,
                                        lineWidth: Theme.Border.standard
                                    )
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedGoals.contains(goal) ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func toggle(_ goal: NellOnboardingGoal) {
        if selectedGoals.contains(goal) {
            selectedGoals.remove(goal)
        } else {
            selectedGoals.insert(goal)
        }
    }
}

private struct TrainingOnboardingPage: View {
    @Binding var displayName: String
    @Binding var trainingContext: NellTrainingContext?

    var body: some View {
        OnboardingPageContainer {
            VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
                OnboardingTitle(
                    title: "Your training context",
                    subtitle: "A name is optional. Choose the setting that most closely matches how you currently move."
                )

                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Text("What should Nell call you?")
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)

                        TextField("Optional name", text: $displayName)
                            .textInputAutocapitalization(.words)
                            .padding(Theme.Spacing.sm)
                            .background(NellPalette.elevatedSurface, in: RoundedRectangle(cornerRadius: NellLayout.buttonRadius))
                    }
                }

                VStack(spacing: Theme.Spacing.sm) {
                    ForEach(NellTrainingContext.allCases) { context in
                        Button {
                            trainingContext = trainingContext == context ? nil : context
                        } label: {
                            HStack {
                                Label(context.title, systemImage: context.symbol)
                                    .font(Theme.FontToken.body)
                                    .foregroundStyle(NellPalette.textPrimary)
                                Spacer()
                                Image(systemName: trainingContext == context ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(trainingContext == context ? NellPalette.primary : NellPalette.textTertiary)
                            }
                            .padding(Theme.Spacing.md)
                            .background(NellPalette.surface, in: RoundedRectangle(cornerRadius: NellLayout.cardRadius))
                            .overlay {
                                RoundedRectangle(cornerRadius: NellLayout.cardRadius)
                                    .stroke(trainingContext == context ? NellPalette.primary : NellPalette.border)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(trainingContext == context ? .isSelected : [])
                    }
                }
            }
        }
    }
}

private struct MovementOnboardingPage: View {
    @Binding var notes: String
    let currentTitle: String?

    var body: some View {
        OnboardingPageContainer {
            VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
                OnboardingTitle(
                    title: "Movement considerations",
                    subtitle: "Optionally record limitations, previous injuries or movements you prefer to avoid. This is self-reported context, not a diagnosis."
                )

                if let currentTitle {
                    Text("Editing \(currentTitle). Clear the note to archive it.")
                } else {
                    Text("This adds a new note. Your other movement considerations stay in Settings.")
                }

                NellCard {
                    TextField(
                        "Example: avoid deep knee flexion for now",
                        text: $notes,
                        axis: .vertical
                    )
                    .lineLimit(5...10)
                }

                NellCoachSuggestionCard(
                    title: "Safety first",
                    message: "Stop when something feels unsafe and seek qualified medical or rehabilitation advice when needed."
                )
            }
        }
    }
}

private struct IntegrationsOnboardingPage: View {
    var body: some View {
        OnboardingPageContainer {
            VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
                OnboardingTitle(
                    title: "Optional connections",
                    subtitle: "You can configure these later in Settings. Manual local features remain available if you skip them."
                )

                IntegrationExplanationCard(
                    title: "Apple Health",
                    detail: "Import compact activity, workout and sleep summaries after granting permission.",
                    symbol: "heart.text.square"
                )

                IntegrationExplanationCard(
                    title: "Coach connection",
                    detail: "Manual tracking works offline. See Settings → AI connection for provider setup, consent and usage controls.",
                    symbol: "key.horizontal"
                )

                NellConfirmationCard(
                    title: "You remain in control",
                    message: "Entries are reviewed before saving, optional services can be left disconnected, and Nell does not diagnose or replace professional care."
                )
            }
        }
    }
}

private struct OnboardingPageContainer<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(NellLayout.screenPadding)
        }
    }
}

private struct OnboardingTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(title)
                .font(Theme.FontToken.largeScreenTitle)
                .foregroundStyle(NellPalette.textPrimary)

            Text(subtitle)
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }
}

private struct IntegrationExplanationCard: View {
    let title: String
    let detail: String
    let symbol: String

    var body: some View {
        NellCard {
            HStack(alignment: .top, spacing: Theme.Spacing.md) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(NellPalette.primary)
                    .frame(width: 42)

                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(title)
                        .font(Theme.FontToken.cardTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                    Text(detail)
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
        }
    }
}

#Preview {
    NellOnboardingView(mode: .initial)
        .modelContainer(PersistenceController.preview.container)
}
