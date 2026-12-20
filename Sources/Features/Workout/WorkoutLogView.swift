import SwiftData
import SwiftUI

/// Workout history plus an editable logging sheet. Natural-language parsing uses
/// the lightweight one-shot route and never saves until the user reviews the draft.
struct WorkoutLogView: View {
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]

    @State private var showingAdd: Bool
    @State private var initialFreeformText: String
    @State private var saved = false
    private let onSaved: () -> Void

    init(initialFreeformText: String? = nil, onSaved: @escaping () -> Void = {}) {
        self.onSaved = onSaved
        _initialFreeformText = State(initialValue: initialFreeformText ?? "")
        _showingAdd = State(initialValue: initialFreeformText != nil)
    }

    var body: some View {
        NellScreen {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Workout History")
                        .font(Theme.FontToken.largeScreenTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                    Text("Manual logs and completed active workouts appear together.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }

                Spacer()

                Button {
                    saved = false
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline)
                        .frame(width: NellLayout.minimumTouchTarget, height: NellLayout.minimumTouchTarget)
                        .background(NellPalette.primary, in: Circle())
                        .foregroundStyle(Color.white)
                }
                .accessibilityLabel("Log a workout")
            }

            if saved {
                Label("Workout saved", systemImage: "checkmark.circle")
            }
            if sessions.isEmpty {
                NellEmptyState(
                    title: "No workouts yet",
                    message: "Log a completed session or start a saved workout plan.",
                    systemImage: "figure.strengthtraining.traditional",
                    actionTitle: "Log workout"
                ) {
                    saved = false
                    showingAdd = true
                }
            } else {
                ForEach(sessions) { session in
                    NellCard {
                        HStack(spacing: Theme.Spacing.sm) {
                            WorkoutMotionView(
                                title: session.sets.first?.exerciseName ?? session.type,
                                type: .exercise,
                                presentation: .compact
                            )
                            .frame(width: 58)

                            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                Text(session.type)
                                    .font(Theme.FontToken.cardTitle)
                                    .foregroundStyle(NellPalette.textPrimary)

                                Text(setsSummary(session))
                                    .font(Theme.FontToken.caption)
                                    .foregroundStyle(NellPalette.textSecondary)

                                Text(session.date, format: .dateTime.month(.abbreviated).day().year())
                                    .font(Theme.FontToken.caption)
                                    .foregroundStyle(NellPalette.textTertiary)
                            }

                            Spacer(minLength: Theme.Spacing.xs)
                        }
                    }
                }
            }
        }
        .navigationTitle("Workouts")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingAdd) {
            WorkoutEntryForm(initialFreeformText: initialFreeformText) {
                initialFreeformText = ""
                saved = true
                onSaved()
            }
        }
    }

    private func setsSummary(_ session: WorkoutSession) -> String {
        var parts = ["\(session.sets.count) set(s)"]
        if let effort = session.perceivedEffort { parts.append("effort \(effort)/10") }
        if let minutes = session.durationMinutes { parts.append("\(minutes) min") }
        return parts.joined(separator: " · ")
    }
}

private struct WorkoutEntryForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.nellManualEntryOnly) private var manualOnly
    @Environment(\.dismiss) private var dismiss

    let onSaved: () -> Void
    @State private var draft: NellWorkoutDraft
    @State private var submission = NellManualSave()
    @State private var setError: String?
    @State private var isParsing = false
    @State private var parseError: String?
    @State private var confirmDetails = false

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }
    private var hasKey: Bool { !manualOnly && NellAIConnection.active != nil }

    init(initialFreeformText: String, onSaved: @escaping () -> Void) {
        self.onSaved = onSaved
        _draft = State(initialValue: NellWorkoutDraft(description: initialFreeformText))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
                    if !manualOnly {
                        extractionCard
                    }

                    if !draft.type.trimmed.isEmpty || !draft.sets.isEmpty {
                        WorkoutMotionView(
                            title: draft.sets.first?.name ?? draft.type,
                            type: .exercise,
                            presentation: .pair,
                            showsLabels: true
                        )
                        .padding(Theme.Spacing.md)
                        .background(
                            NellPalette.elevatedSurface,
                            in: RoundedRectangle(cornerRadius: NellLayout.featuredRadius, style: .continuous)
                        )
                    }

                    NellSectionHeader(title: "Session")
                    NellCard {
                        VStack(spacing: Theme.Spacing.sm) {
                            TextField("Type, e.g. Push / Run", text: $draft.type)
                                .frame(minHeight: NellLayout.minimumTouchTarget)
                            Divider()
                            LabeledContent("Effort") {
                                NellRatingPicker(title: "Effort", value: $draft.effort, maximum: 10)
                                    .labelsHidden()
                            }
                            Divider()
                            TextField("Duration in minutes (optional)", text: $draft.duration)
                                .keyboardType(.numberPad)
                                .frame(minHeight: NellLayout.minimumTouchTarget)
                        }
                    }

                    NellSectionHeader(title: "Add a set")
                    NellCard {
                        VStack(spacing: Theme.Spacing.sm) {
                            TextField("Exercise", text: $draft.pending.name)
                                .frame(minHeight: NellLayout.minimumTouchTarget)
                            Divider()
                            TextField("Reps", text: $draft.pending.reps)
                                .keyboardType(.numberPad)
                                .frame(minHeight: NellLayout.minimumTouchTarget)
                            Divider()
                            TextField("Weight kg (optional)", text: $draft.pending.load)
                                .keyboardType(.decimalPad)
                                .frame(minHeight: NellLayout.minimumTouchTarget)
                            Button("Add set", action: addSet)
                                .buttonStyle(.nellSecondary)
                                .disabled(draft.pending == NellWorkoutSetDraft())
                            if let setError {
                                Label(setError, systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(NellPalette.destructive)
                            }
                        }
                    }

                    if !draft.sets.isEmpty {
                        NellSectionHeader(
                            title: "Sets to save",
                            subtitle: "Review the details before saving."
                        )

                        NellCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(draft.sets.enumerated()), id: \.offset) { index, set in
                                    HStack {
                                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                            Text(set.name)
                                                .font(Theme.FontToken.body)
                                            Text(setLabel(set))
                                                .font(Theme.FontToken.caption)
                                                .foregroundStyle(NellPalette.textSecondary)
                                        }
                                        Spacer()
                                        Button(role: .destructive) {
                                            guard draft.sets.indices.contains(index), draft.sets[index] == set else { return }
                                            draft.sets.remove(at: index)
                                        } label: {
                                            Image(systemName: "trash")
                                                .frame(minWidth: 44, minHeight: 44)
                                        }
                                        .accessibilityLabel("Remove set \(index + 1), \(set.name)")
                                    }
                                    .padding(Theme.Spacing.md)
                                    Divider()
                                }
                            }
                        }
                    }
                }
                .padding(NellLayout.screenPadding)
            }
            .background(NellPalette.groupedBackground)
            .navigationTitle("New Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if draft.description.trimmed.isEmpty { save() }
                        else { confirmDetails = true }
                    }
                    .disabled(draft.type.trimmed.isEmpty || submission.blocked || isParsing)
                }
            }
            .confirmationDialog("Save the reviewed workout?", isPresented: $confirmDetails, titleVisibility: .visible) {
                Button("Save workout details", action: save)
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("History keeps the session fields and added sets. The description is only used to fill in this draft.")
            }
            .onChange(of: draft) {
                setError = nil
                submission.clearMessage()
            }
            .protectDraft(!submission.saved && draft != NellWorkoutDraft(), closeTitle: "Cancel",
                          message: submission.message)
        }
    }

    private var extractionCard: some View {
        NellCard {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                NellTextField(
                    title: "Describe it",
                    text: $draft.description,
                    prompt: "e.g. push day — bench 3 × 8 at 60 kg",
                    axis: .vertical,
                    lineLimit: 2...6
                )

                Button {
                    parseWithAI()
                } label: {
                    if isParsing {
                        HStack(spacing: Theme.Spacing.xs) {
                            ProgressView().tint(Color.white)
                            Text("Filling in…")
                        }
                    } else {
                        Label("Fill in with AI", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.nellPrimary)
                .disabled(draft.description.trimmed.isEmpty || isParsing || !hasKey)

                Text("Review the session and sets below. Suggestions fill blank fields only. Check for missing sets before saving.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !hasKey {
                    Text("Manual logging works without a Coach connection.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }

                if let parseError {
                    Label(parseError, systemImage: "exclamationmark.triangle")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.destructive)
                }
            }
        }
    }

    private func parseWithAI() {
        parseError = nil
        guard hasKey else {
            parseError = "AI is offline. Review AI connection in Settings."
            return
        }

        guard !isParsing, !draft.description.trimmed.isEmpty else { return }
        let original = draft
        isParsing = true
        Task { @MainActor in
            defer { isParsing = false }
            do {
                let parsed = try await AIClientFactory.makeDefault()
                    .parseWorkout(text: original.description.trimmed)
                try draft.apply(parsed, requestedFor: original)
            } catch let problem as NellDraftError {
                parseError = problem.message
            } catch {
                parseError = AIErrorMessage.describe(error, operation: "workout")
            }
        }
    }

    private func addSet() {
        do {
            try draft.addSet()
            setError = nil
        } catch {
            setError = error.localizedDescription
        }
    }

    private func setLabel(_ set: NellWorkoutSetDraft) -> String {
        let load = set.load.trimmed.isEmpty ? "load not recorded" : "\(set.load.trimmed) kg"
        return "\(set.reps.trimmed) reps · \(load)"
    }

    private func save() {
        guard !isParsing else { return }
        if submission.submit({ try repo.addWorkoutChecked(draft.session()) }) {
            onSaved()
            dismiss()
        }
    }
}

#Preview {
    NavigationStack { WorkoutLogView() }
        .modelContainer(PersistenceController.preview.container)
}
