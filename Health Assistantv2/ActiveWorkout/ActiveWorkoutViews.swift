import Foundation
import SwiftData
import SwiftUI

struct WorkoutSaveFailure: Identifiable {
    let id = UUID()
    let message: String

    init(_ error: Error) {
        switch error {
        case NellCheckedWriteError.pendingChanges:
            message = "Other changes are still pending. Finish saving those changes, then try again."
        case is WorkoutWriteError:
            message = "This workout has changed. Check Execution History and reopen the workout."
        default:
            message = "Nell couldn’t save this change. Check available storage and try again."
        }
    }

    @MainActor var alert: Alert {
        Alert(title: Text("Workout change wasn’t saved"), message: Text(message), dismissButton: .default(Text("OK")))
    }
}

@MainActor
private func performWorkoutAction(_ failure: Binding<WorkoutSaveFailure?>, _ action: () throws -> Void) {
    do { try action() }
    catch { failure.wrappedValue = WorkoutSaveFailure(error) }
}

// MARK: - History and resume list

struct ActiveWorkoutsView: View {
    @Query(sort: \ActiveWorkoutSession.updatedAt, order: .reverse)
    private var sessions: [ActiveWorkoutSession]

    var body: some View {
        List {
            Section {
                if resumable.isEmpty {
                    Text("No workout is currently in progress.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(resumable, id: \.id) { session in
                        NavigationLink {
                            ActiveWorkoutView(session: session)
                        } label: {
                            sessionRow(session)
                        }
                    }
                }
            } header: {
                Text("Continue")
            } footer: {
                Text("Timers use saved timestamps, so an interrupted workout can resume without losing its place.")
            }

            if !finished.isEmpty {
                Section("Recent") {
                    ForEach(finished.prefix(20), id: \.id) { session in
                        NavigationLink {
                            ActiveWorkoutView(session: session)
                        } label: {
                            sessionRow(session)
                        }
                    }
                }
            }
        }
        .navigationTitle("Active workouts")
    }

    private var resumable: [ActiveWorkoutSession] {
        ActiveWorkoutSession.resumeOrder(sessions)
    }

    private var finished: [ActiveWorkoutSession] {
        sessions.filter { $0.status == .completed || $0.status == .abandoned }
    }

    private func sessionRow(_ session: ActiveWorkoutSession) -> some View {
        HStack(spacing: 12) {
            Image(systemName: session.hasSavedWorkout ? "checkmark.circle.fill" : "figure.run.circle")
                .foregroundStyle(session.hasSavedWorkout ? Theme.moss : Theme.evergreen)
                .font(.title3)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(session.titleSnapshot)
                    .font(.headline)
                Text(sessionRowDetail(session))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func sessionRowDetail(_ session: ActiveWorkoutSession) -> String {
        var parts = [session.executionLabel]
        parts.append(activeDurationLabel(session.elapsedSeconds(at: session.completedAt ?? .now)))
        if let location = session.locationNameSnapshot { parts.append(location) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Plan launcher

/// Reuses an unfinished execution for the same plan, otherwise creates a fresh,
/// durable snapshot before presenting the workout screen.
struct ActiveWorkoutLauncherView: View {
    @Environment(\.modelContext) private var modelContext
    let plan: WorkoutPlan

    @State private var session: ActiveWorkoutSession?
    @State private var errorMessage: String?

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }

    var body: some View {
        Group {
            if let session {
                ActiveWorkoutView(session: session)
            } else if let errorMessage {
                VStack {
                    ContentUnavailableView(
                        "Cannot start workout",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage)
                    )
                    Button("Try again") { prepare() }
                }
            } else {
                ProgressView("Preparing workout…")
                    .task { prepare() }
            }
        }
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

// MARK: - Main execution screen

struct ActiveWorkoutView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Bindable var session: ActiveWorkoutSession
    // Optional presentation supplied by Nell; legacy launch paths keep working.
    var movementGuide: AnyView? = nil

    @State private var failure: WorkoutSaveFailure?
    @State private var showingFinish = false
    @State private var showingAbandonConfirmation = false
    @State private var showingMusic = false
    @State private var showingLiveActivitySettings = false
    @State private var feedbackSaved = false
    @State private var adjustmentStep: ActiveWorkoutStep?
    @State private var previousPerformance: NellExercisePerformanceSession?
    @State private var previousStepID: UUID?

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    workoutHeader(now: timeline.date)
                    if feedbackSaved {
                        Label("Movement feedback saved", systemImage: "checkmark.circle")
                    }

                    if session.status == .completed || session.status == .abandoned {
                        finishedCard(now: timeline.date)
                    } else {
                        if session.status == .paused {
                            pausedCard
                        }

                        if session.restStartedAt != nil {
                            restCard(now: timeline.date)
                        }

                        if let step = session.currentStep {
                            if let movementGuide {
                                movementGuide
                            }

                            ActiveWorkoutStepCard(
                                session: session,
                                step: step,
                                now: timeline.date,
                                previous: previousStepID == step.id ? previousPerformance : nil,
                                failure: $failure
                            )

                            MovementFeedbackStepSummaryView(stepID: step.id)

                            Button {
                                feedbackSaved = false
                                adjustmentStep = step
                            } label: {
                                Label("Adjust", systemImage: "slider.horizontal.3")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(session.status != .inProgress)
                            .accessibilityHint("Record how this exercise felt and what you changed")

                            navigationControls
                        }
                        finishCard
                    }
                }
                .padding(.horizontal, NellLayout.screenPadding)
                .padding(.vertical, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.section)
            }
            .background(NellAtmosphere())
        }
        .navigationTitle(session.titleSnapshot)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.currentStep?.id) {
            previousPerformance = nil
            previousStepID = nil
            guard let step = session.currentStep, step.type.supportsReps else { return }
            let id = step.id
            let results = await NellExercisePerformance.load(
                title: step.title, exerciseID: step.exerciseIDSnapshot,
                before: session.startedAt, repository: repo
            )
            guard !Task.isCancelled, session.currentStep?.id == id else { return }
            previousPerformance = results.first
            previousStepID = id
        }
        .toolbar { toolbarContent }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                performWorkoutAction($failure) { try repo.recoverActiveWorkout(session) }
            }
        }
        .alert(item: $failure) { $0.alert }
        .sheet(isPresented: $showingFinish) {
            NavigationStack {
                ActiveWorkoutCompletionView(session: session)
            }
        }
        .sheet(isPresented: $showingMusic) {
            NavigationStack { NellWorkoutMusicView() }
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showingLiveActivitySettings) {
            NavigationStack {
                NellWorkoutActivitySettingsView()
            }
        }
        .sheet(item: $adjustmentStep) { step in
            NavigationStack {
                MovementFeedbackEditorView(session: session, step: step) { feedbackSaved = true }
            }
        }
        .confirmationDialog(
            "End this workout early?",
            isPresented: $showingAbandonConfirmation,
            titleVisibility: .visible
        ) {
            Button("End without logging", role: .destructive) {
                performWorkoutAction($failure) { try repo.abandonActiveWorkout(session) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Completed steps remain in the local execution history, but no completed workout is added to the dashboard.")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if session.status == .inProgress {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    performWorkoutAction($failure) { try repo.pauseActiveWorkout(session) }
                } label: {
                    Label("Pause workout", systemImage: "pause.fill")
                }
            }
        } else if session.status == .paused {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    performWorkoutAction($failure) { try repo.resumeActiveWorkout(session) }
                } label: {
                    Label("Resume workout", systemImage: "play.fill")
                }
            }
        }

        if session.status == .inProgress || session.status == .paused {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button {
                        showingLiveActivitySettings = true
                    } label: {
                        Label("Lock Screen & Live Activities", systemImage: "lock.rectangle")
                    }
                    Button {
                        showingMusic = true
                    } label: {
                        Label("Music controls", systemImage: "music.note")
                    }
                    Button("End workout early", role: .destructive) {
                        showingAbandonConfirmation = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More workout options")
            }
        }
    }

    private func workoutHeader(now: Date) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellAdaptiveRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.executionLabel)
                        .font(Theme.FontToken.eyebrow)
                        .tracking(0.5)
                        .foregroundStyle(Theme.moss)
                    Text(activeClockLabel(session.elapsedSeconds(at: now)))
                        .font(Theme.FontToken.metric)
                        .foregroundStyle(NellPalette.textPrimary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Elapsed \(activeClockLabel(session.elapsedSeconds(at: now))), \(session.executionLabel.lowercased())")
                Spacer()
                Text(stepProgressText)
                    .font(Theme.FontToken.secondaryBody.weight(.semibold).monospacedDigit())
                    .foregroundStyle(NellPalette.textSecondary)
                NellPortrait(pose: session.restStartedAt == nil ? .training : .resting, size: 68)
            }

            ProgressView(value: session.progressFraction)
                .progressViewStyle(NellBarStyle())
                .accessibilityLabel("Workout progress")
                .accessibilityIdentifier("active.progress")
                .accessibilityValue("\(Int(session.progressFraction * 100)) percent, \(stepProgressText)")

            NellAdaptiveRow {
                if let location = session.locationNameSnapshot {
                    Label(location, systemImage: "mappin.and.ellipse")
                }
                if let target = session.targetEffortSnapshot {
                    Label("Target \(target)/10", systemImage: "gauge.with.dots.needle.50percent")
                }
            }
            .font(.caption)
            .foregroundStyle(NellPalette.textSecondary)

            if session.isResumable {
                NellGlassGroup {
                    NellAdaptiveRow(spacing: Theme.Spacing.xs) {
                        Button {
                            showingMusic = true
                        } label: {
                            Label("Music", systemImage: "music.note")
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .nellGlassPill(interactive: true)
                        }
                        .accessibilityIdentifier("active.music")
                        Button {
                            showingLiveActivitySettings = true
                        } label: {
                            Label("Lock Screen", systemImage: "lock.rectangle")
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .nellGlassPill(interactive: true)
                        }
                        .accessibilityIdentifier("active.liveActivity")
                        Spacer(minLength: 0)
                    }
                }
                .font(Theme.FontToken.secondaryBody.weight(.medium))
                .foregroundStyle(NellPalette.primary)
                .buttonStyle(.plain)
            }
        }
        .padding(Theme.Spacing.md)
        .nellGlassHero()
    }

    private var stepProgressText: String {
        let total = session.orderedSteps.count
        if total == 0 { return "No steps" }
        guard let index = session.selectedStepIndex else { return "\(total) of \(total) resolved" }
        return "Step \(index + 1) of \(total)"
    }

    private var pausedCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.circle.fill")
                .font(.title2)
                .foregroundStyle(Theme.honey)
            VStack(alignment: .leading, spacing: 2) {
                Text("Workout paused")
                    .font(.headline)
                Text("Resume when you are ready. Elapsed workout time is not increasing.")
                    .font(.subheadline)
                    .foregroundStyle(NellPalette.textSecondary)
            }
            Spacer()
            Button("Resume") { performWorkoutAction($failure) { try repo.resumeActiveWorkout(session) } }
                .buttonStyle(.borderedProminent)
                .tint(Theme.evergreen)
        }
        .card()
    }

    private func restCard(now: Date) -> some View {
        let remaining = session.remainingRestSeconds(at: now) ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            NellAdaptiveRow {
                Label(
                    remaining == 0 ? "Rest complete" : (session.status == .paused ? "Rest paused" : "Rest remaining"),
                    systemImage: remaining == 0 ? "checkmark.circle" : "pause.circle"
                )
                    .font(.headline)
                    .foregroundStyle(NellPalette.amberInk)
                Spacer()
                if remaining > 0 {
                    Text(activeClockLabel(remaining))
                        .font(Theme.FontToken.tileValue)
                        .foregroundStyle(NellPalette.amberInk)
                }
            }

            ProgressView(
                value: Double(max((session.restDurationSeconds ?? 1) - remaining, 0)),
                total: Double(max(session.restDurationSeconds ?? 1, 1))
            )
            .progressViewStyle(NellBarStyle(tint: NellPalette.amberInk))
            .accessibilityLabel(remaining == 0 ? "Rest complete" : "Rest countdown")
            .accessibilityValue(activeClockLabel(remaining))
            .accessibilityIdentifier("active.rest")

            NellAdaptiveRow(spacing: Theme.Spacing.xs) {
                Button("-15 sec") {
                    performWorkoutAction($failure) { try repo.adjustRestTimer(for: session, by: -15) }
                }
                    .buttonStyle(.bordered)
                    .disabled(remaining == 0 || session.status != .inProgress)
                Button("+15 sec") {
                    performWorkoutAction($failure) { try repo.adjustRestTimer(for: session, by: 15) }
                }
                    .buttonStyle(.bordered)
                    .disabled(session.status != .inProgress)
                Spacer()
                Button(remaining > 0 ? "Skip rest" : "Continue") {
                    performWorkoutAction($failure) { try repo.clearRestTimer(for: session) }
                }
                .buttonStyle(.bordered)
                .disabled(session.status != .inProgress)
            }
        }
        .padding(Theme.Spacing.md)
        .nellGlassCard(tint: NellPalette.amberInk)
    }

    private var navigationControls: some View {
        HStack(spacing: 10) {
            Button {
                performWorkoutAction($failure) { try repo.moveToPreviousActiveWorkoutStep(session) }
            } label: {
                Label("Back", systemImage: "chevron.left")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled((session.selectedStepIndex ?? 0) <= 0 || session.status == .paused)

            Button {
                performWorkoutAction($failure) { try repo.moveToNextActiveWorkoutStep(session) }
            } label: {
                Label("Next", systemImage: "chevron.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(
                (session.selectedStepIndex ?? 0) >= max(session.orderedSteps.count - 1, 0)
                    || session.status == .paused
            )
        }
    }

    private var finishCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if session.isPlanResolved {
                Label("All movements reviewed", systemImage: "checkmark.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.moss)
            } else {
                Text("Unfinished movements · \(session.unresolvedSteps.count)")
                    .font(.headline)
                Text("Review the plan or save a partial workout with the sets you recorded.")
                    .font(.subheadline)
            }
            if session.isPlanResolved && session.currentStep == nil {
                Button("Review last movement") {
                    performWorkoutAction($failure) { try repo.moveToPreviousActiveWorkoutStep(session) }
                }
                .disabled(session.status != .inProgress)
            }
            Button(session.isPlanResolved ? "Finish workout" : "Review and finish") {
                showingFinish = true
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.evergreen)
            .accessibilityIdentifier("active.finish")
        }
        .card()
    }

    private func finishedCard(now: Date) -> some View {
        let isDurable = session.hasSavedWorkout
        return VStack(alignment: .leading, spacing: 12) {
            Label(
                session.executionLabel,
                systemImage: isDurable ? "checkmark.seal.fill" : "stop.circle"
            )
            .font(.title3.weight(.semibold))
            .foregroundStyle(isDurable ? Theme.moss : .secondary)

            if session.status == .completed && !isDurable {
                Text("Nell can’t verify a workout log for this execution. Check workout history before logging anything manually.")
            }
            Text("Duration: \(activeDurationLabel(session.elapsedSeconds(at: session.completedAt ?? now)))")
            if let effort = session.actualEffort {
                Text("Effort: \(effort)/10")
            }
            if let notes = session.notes, !notes.isEmpty {
                Text(notes)
                    .foregroundStyle(NellPalette.textSecondary)
            }

            Text("\(session.steps.filter { $0.status == .completed }.count) completed · \(session.steps.filter { $0.status == .skipped }.count) skipped")
                .font(.subheadline)
                .foregroundStyle(NellPalette.textSecondary)

            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.evergreen)
        }
        .card()
    }
}

// MARK: - Current step

private struct ActiveWorkoutStepCard: View {
    @Environment(\.modelContext) private var modelContext
    let session: ActiveWorkoutSession
    @Bindable var step: ActiveWorkoutStep
    let now: Date
    let previous: NellExercisePerformanceSession?
    @Binding var failure: WorkoutSaveFailure?
    @State private var setSubmission = NellManualSave()
    @State private var failedEdit: StepEdit?

    private struct StepEdit: Identifiable {
        let id = UUID()
        let stepID: UUID
        let message: String
        let apply: @MainActor (ActiveWorkoutStep) -> Void
    }

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }
    private var isInteractive: Bool { session.status == .inProgress }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            stepHeader

            if let instruction = step.instruction, !instruction.isEmpty {
                Text(instruction)
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)
                    .lineSpacing(2)
            }

            plannedDetails
            Divider()

            if let failedEdit {
                Label(failedEdit.message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(NellPalette.destructive)
            }
            if step.status == .completed || step.status == .skipped {
                resolvedControls
            } else {
                executionControls.disabled(!isInteractive)
                actionControls
            }
        }
        .card()
        .alert(item: $failedEdit) { edit in
            Alert(title: Text("Change wasn’t saved"), message: Text(edit.message),
                  primaryButton: .default(Text("Retry")) {
                      guard edit.stepID == step.id else {
                          failure = WorkoutSaveFailure(WorkoutWriteError.invalidStep)
                          return
                      }
                      editStep(edit.apply)
                  },
                  secondaryButton: .destructive(Text("Discard change")))
        }
    }

    private var stepHeader: some View {
        NellAdaptiveRow {
            NellIconBadge(symbol: step.type.systemImage, tint: NellPalette.training)
            VStack(alignment: .leading, spacing: 3) {
                Text(step.type.displayName.uppercased())
                    .font(Theme.FontToken.eyebrow)
                    .tracking(0.7)
                    .foregroundStyle(NellPalette.training)
                Text(step.title)
                    .font(Theme.FontToken.sectionTitle)
                    .foregroundStyle(NellPalette.textPrimary)
                if step.side != .none {
                    Text(step.side.displayName)
                        .font(.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
            Spacer()
            Text(step.status.displayName)
                .font(.caption.weight(.medium))
                .foregroundStyle(NellPalette.textSecondary)
        }
    }

    private var plannedDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Planned")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NellPalette.textSecondary)
            Text(activeStepPlanSummary(step))
                .font(Theme.FontToken.secondaryBody.weight(.semibold).monospacedDigit())
                .foregroundStyle(NellPalette.textPrimary)
            if let equipment = step.equipmentNameSnapshot {
                Label(equipment, systemImage: "dumbbell")
                    .font(.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
            if let notes = step.plannedNotes {
                Text(notes)
                    .font(.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var executionControls: some View {
        if step.type.supportsSets || step.type.supportsReps {
            setControls
        }

        if step.type.supportsDuration {
            timerControls
        }

        if step.type.supportsDistance {
            distanceControls
        }
    }

    private var setControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            NellAdaptiveRow {
                Text("Set \(min(step.completedSets + 1, step.plannedSetCount)) of \(step.plannedSetCount)")
                    .font(Theme.FontToken.cardTitle.monospacedDigit())
                Spacer()
                Text("\(step.completedSets) completed")
                    .font(.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
            .padding(Theme.Spacing.sm)
            .nellGlassCard(radius: Theme.Radius.button, tint: NellPalette.training)

            if step.type.supportsReps {
                previousSetCard
                Stepper(
                    step.actualReps == nil && step.plannedReps == nil
                        ? "Reps not recorded" : "Reps: \(actualRepsBinding.wrappedValue)",
                    value: actualRepsBinding,
                    in: 1...200
                )
            }

            if step.type.supportsLoad {
                Stepper(
                    step.actualWeightKilograms == nil && step.plannedWeightKilograms == nil
                        ? "Weight not recorded" : "Weight: \(String(format: "%.1f", actualWeightBinding.wrappedValue)) kg",
                    value: actualWeightBinding,
                    in: 0...500,
                    step: 0.5
                )
            }

            let ordinal = step.completedSets + 1
            Button {
                guard step.completedSets + 1 == ordinal else { return }
                let saved = setSubmission.submit {
                    _ = try repo.completeActiveWorkoutSet(
                        step,
                        reps: step.actualReps ?? step.plannedReps,
                        weightKilograms: step.actualWeightKilograms ?? step.plannedWeightKilograms
                    )
                }
                if saved {
                    // Ignore a second tap on the same button as it advances to the next set.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        setSubmission = NellManualSave()
                    }
                }
            } label: {
                Label("Complete set", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.nellPrimary)
            .disabled(!isInteractive || setSubmission.blocked || step.completedSets >= step.plannedSetCount)
            .accessibilityIdentifier("active.complete.set")
            if let message = setSubmission.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(NellPalette.destructive)
            }

            if !step.recordedSets.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Recorded this session").font(.caption.weight(.semibold))
                    ForEach(step.recordedSets.filter(\.individuallyRecorded), id: \.ordinal) { set in
                        HStack {
                            Text("Set \(set.ordinal)")
                            Spacer()
                            Text(NellExercisePerformance.setLabel(reps: set.reps, weight: set.weight))
                        }
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var previousSetCard: some View {
        let ordinal = step.completedSets + 1
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            NellAdaptiveRow {
                Text("Previous performance")
                    .font(Theme.FontToken.secondaryBody.weight(.semibold))
                Spacer()
                NavigationLink {
                    NellExerciseHistoryView(title: step.title, exerciseID: step.exerciseIDSnapshot)
                } label: {
                    Label("History", systemImage: "chart.line.uptrend.xyaxis")
                        .font(Theme.FontToken.eyebrow)
                        .frame(minHeight: NellLayout.minimumTouchTarget)
                }
                .accessibilityIdentifier("active.exercise.history")
            }
            if let previous {
                Text(previous.date, format: .dateTime.month(.abbreviated).day().year())
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
                if let set = previous.sets.first(where: { $0.ordinal == ordinal }) {
                    NellAdaptiveRow {
                        Text(NellExercisePerformance.setLabel(reps: set.reps, weight: set.weight))
                            .font(Theme.FontToken.cardTitle.monospacedDigit())
                            .foregroundStyle(NellPalette.textPrimary)
                            .accessibilityIdentifier("active.previous.set")
                        Spacer()
                        Button("Use values") {
                            editStep { target in
                                if let reps = set.reps { target.actualReps = reps }
                                if target.type.supportsLoad, let weight = set.weight {
                                    target.actualWeightKilograms = weight
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(!isInteractive || set.individuallyRecorded == false ||
                                  (set.reps == nil && set.weight == nil) ||
                                  (set.reps.map { !(1...200).contains($0) } ?? false) ||
                                  (set.weight.map { !((0...500).contains($0)) } ?? false))
                    }
                    Text(set.provenance)
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                } else {
                    Text("No recorded value for set \(ordinal).")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            } else {
                Text("No matching previous workout recorded.")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
        .padding(Theme.Spacing.sm)
        .background(NellPalette.elevatedSurface, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
    }

    private var timerControls: some View {
        VStack(spacing: 10) {
            Text(timerDisplay)
                .font(Theme.FontToken.metric)
                .foregroundStyle(NellPalette.textPrimary)
                .frame(maxWidth: .infinity)

            if let remaining = step.timerRemainingSeconds(at: now), remaining == 0 {
                Text("Target time reached")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.moss)
            }

            HStack(spacing: 10) {
                Button {
                    if step.timerIsRunning {
                        performWorkoutAction($failure) { try repo.pauseActiveStepTimer(step) }
                    } else {
                        performWorkoutAction($failure) { try repo.startActiveStepTimer(step) }
                    }
                } label: {
                    Label(step.timerIsRunning ? "Pause" : "Start", systemImage: step.timerIsRunning ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.evergreen)
                .disabled(!isInteractive)

                Button("Reset") { performWorkoutAction($failure) { try repo.resetActiveStepTimer(step) } }
                    .buttonStyle(.bordered)
                    .disabled(!isInteractive)
            }
        }
    }

    private var distanceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(
                step.actualDistanceMeters == nil && step.plannedDistanceMeters == nil
                    ? "Distance not recorded" : "Actual distance: \(activeDistanceLabel(actualDistanceBinding.wrappedValue))",
                value: actualDistanceBinding,
                in: 0...200_000,
                step: distanceIncrement
            )
        }
    }

    private var actionControls: some View {
        NellAdaptiveRow {
            Button("Skip") { performWorkoutAction($failure) { try repo.skipActiveWorkoutStep(step) } }
                .buttonStyle(.bordered)
                .disabled(!isInteractive)

            Button {
                performWorkoutAction($failure) { try repo.completeActiveWorkoutStep(step) }
            } label: {
                Text(step.type.supportsSets ? "Complete step" : "Done")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.nellSecondary)
            .disabled(!isInteractive)
        }
    }

    private var resolvedControls: some View {
        HStack {
            Label(
                step.status.displayName,
                systemImage: step.status == .completed ? "checkmark.circle.fill" : "forward.end.circle"
            )
            .foregroundStyle(step.status == .completed ? Theme.moss : .secondary)
            Spacer()
            Button("Reopen") { performWorkoutAction($failure) { try repo.reopenActiveWorkoutStep(step) } }
                .buttonStyle(.bordered)
                .disabled(!isInteractive)
        }
    }

    private func editStep(_ edit: @escaping @MainActor (ActiveWorkoutStep) -> Void) {
        do {
            try repo.updateActiveWorkoutStep(step) { edit(step) }
            failedEdit = nil
        } catch {
            failedEdit = StepEdit(stepID: step.id, message: WorkoutSaveFailure(error).message, apply: edit)
        }
    }

    private var actualRepsBinding: Binding<Int> {
        Binding(
            get: { step.actualReps ?? step.plannedReps ?? 0 },
            set: { value in editStep { $0.actualReps = value } }
        )
    }

    private var actualWeightBinding: Binding<Double> {
        Binding(
            get: { step.actualWeightKilograms ?? step.plannedWeightKilograms ?? 0 },
            set: { value in editStep { $0.actualWeightKilograms = value } }
        )
    }

    private var actualDistanceBinding: Binding<Double> {
        Binding(
            get: { step.actualDistanceMeters ?? step.plannedDistanceMeters ?? 0 },
            set: { value in editStep { $0.actualDistanceMeters = value } }
        )
    }

    private var distanceIncrement: Double {
        let target = step.plannedDistanceMeters ?? 0
        return target > 0 && target < 1_000 ? 25 : 100
    }

    private var timerDisplay: String {
        if let remaining = step.timerRemainingSeconds(at: now) {
            return activeClockLabel(remaining)
        }
        return activeClockLabel(step.timerElapsedSeconds(at: now))
    }
}

// MARK: - Completion

// Owned by the sheet. Cancel drops only the draft, and a failed save leaves
// both fields untouched for a retry.
struct ActiveWorkoutFinishDraft: Equatable {
    var effort: Int?
    var notes: String

    init(session: ActiveWorkoutSession) {
        effort = session.actualEffort
        notes = session.notes ?? ""
    }

    @MainActor
    func save(_ session: ActiveWorkoutSession, using repo: HealthDataRepository) throws -> WorkoutCompletionOutcome {
        try repo.finishActiveWorkout(session, actualEffort: effort, notes: notes)
    }
}

private struct ActiveWorkoutCompletionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let session: ActiveWorkoutSession

    @State private var draft: ActiveWorkoutFinishDraft
    @State private var failure: WorkoutSaveFailure?
    @State private var submission = NellManualSave()
    @State private var confirmPartial = false
    @State private var pendingMovement: UUID?

    private var edited: Bool { draft != ActiveWorkoutFinishDraft(session: session) }

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }

    init(session: ActiveWorkoutSession) {
        self.session = session
        _draft = State(initialValue: ActiveWorkoutFinishDraft(session: session))
    }

    var body: some View {
        Form {
            Section {
                Label("\(completedCount) completed step(s)", systemImage: "checkmark.circle")
                if skippedCount > 0 {
                    Label("\(skippedCount) skipped step(s)", systemImage: "forward.end.circle")
                }
                Label(
                    activeDurationLabel(session.elapsedSeconds()),
                    systemImage: "clock"
                )
            } header: {
                Text("Summary")
            }

            if !session.isPlanResolved {
                Section("Unfinished movements") {
                    ForEach(session.unresolvedSteps, id: \.id) { step in
                        Button {
                            if edited { pendingMovement = step.id } else { returnToMovement(step.id) }
                        } label: {
                            Label("Go to \(step.order + 1). \(step.title)", systemImage: "arrow.turn.up.left")
                        }
                        .disabled(session.status != .inProgress)
                    }
                    if session.status == .paused {
                        Text("Resume the workout to return to a movement.")
                    }
                    Text("Saving a partial workout keeps your recorded sets and adds a workout to history. To end without logging, cancel and choose End workout early.")
                }
            }

            Section("How hard was it?") {
                NellRatingPicker(title: "Effort", value: $draft.effort, maximum: 10)
            }

            Section("Notes") {
                TextField("Optional workout notes", text: $draft.notes, axis: .vertical)
                    .lineLimit(3...7)
            }
        }
        .navigationTitle("Finish workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(session.isPlanResolved ? "Save workout" : "Save partial") {
                    if session.isPlanResolved { save() }
                    else { confirmPartial = true }
                }
                .disabled(submission.blocked)
                .accessibilityIdentifier("active.finish.save")
            }
        }
        .confirmationDialog("Save a partial workout?", isPresented: $confirmPartial, titleVisibility: .visible) {
            Button("Save partial workout") { save() }
            Button("Keep reviewing", role: .cancel) {}
        } message: {
            Text("This ends the session and logs your recorded work. Unfinished movements will stay marked as unfinished.")
        }
        .confirmationDialog("Discard finish notes and effort to return to this movement?", isPresented: Binding(
            get: { pendingMovement != nil }, set: { if !$0 { pendingMovement = nil } }
        ), titleVisibility: .visible, presenting: pendingMovement) { id in
            Button("Discard changes", role: .destructive) { returnToMovement(id) }
            Button("Keep editing", role: .cancel) {}
        }
        .protectDraft(edited, closeTitle: "Cancel", message: submission.message)
        .alert(item: $failure) { $0.alert }
    }

    private func returnToMovement(_ id: UUID) {
        performWorkoutAction($failure) {
            guard let index = session.orderedSteps.firstIndex(where: { $0.id == id })
            else { throw WorkoutWriteError.invalidStep }
            try repo.moveActiveWorkout(session, to: index)
            dismiss()
        }
    }

    private func save() {
        let saved = submission.submit {
            switch try draft.save(session, using: repo) {
            case .saved: break
            case .alreadySaved, .needsHistoryReview, .abandoned:
                throw WorkoutWriteError.staleSession
            }
        }
        if saved { dismiss() }
    }

    private var completedCount: Int {
        session.steps.filter { $0.status == .completed }.count
    }

    private var skippedCount: Int {
        session.steps.filter { $0.status == .skipped }.count
    }
}

// MARK: - Formatting

private func activeStepPlanSummary(_ step: ActiveWorkoutStep) -> String {
    var parts: [String] = []
    if let sets = step.plannedSets, let reps = step.plannedReps {
        parts.append("\(sets) × \(reps)")
    } else if let sets = step.plannedSets {
        parts.append("\(sets) set(s)")
    } else if let reps = step.plannedReps {
        parts.append("\(reps) reps")
    }
    if let duration = step.plannedDurationSeconds {
        parts.append(activeDurationLabel(duration))
    }
    if let distance = step.plannedDistanceMeters {
        parts.append(activeDistanceLabel(distance))
    }
    if let weight = step.plannedWeightKilograms {
        parts.append(String(format: "%g kg", weight))
    }
    if let rest = step.plannedRestSeconds {
        parts.append("rest \(activeDurationLabel(rest))")
    }
    return parts.isEmpty ? "Complete when ready" : parts.joined(separator: " · ")
}

private func activeClockLabel(_ seconds: Int) -> String {
    let safe = max(seconds, 0)
    let hours = safe / 3_600
    let minutes = (safe % 3_600) / 60
    let remainder = safe % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, remainder)
    }
    return String(format: "%02d:%02d", minutes, remainder)
}

private func activeDurationLabel(_ seconds: Int) -> String {
    let safe = max(seconds, 0)
    if safe < 60 { return "\(safe) sec" }
    let minutes = safe / 60
    let remainder = safe % 60
    return remainder == 0 ? "\(minutes) min" : "\(minutes)m \(remainder)s"
}

private func activeDistanceLabel(_ meters: Double) -> String {
    meters >= 1_000
        ? String(format: "%.2f km", meters / 1_000)
        : String(format: "%.0f m", meters)
}

#Preview {
    NavigationStack { ActiveWorkoutsView() }
        .modelContainer(PersistenceController.preview.container)
}
