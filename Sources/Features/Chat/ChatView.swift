import SwiftData
import SwiftUI

/// The app's front door: a chat with the assistant. Freeform logging renders inline
/// confirmation cards; future workout-plan requests render editable saved-plan drafts.
struct ChatView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Optional externally-owned engine. The shell injects one so the
    /// conversation survives tab switches instead of resetting every time the
    /// Coach destination is rebuilt.
    @Binding var sharedEngine: ChatEngine?
    @Environment(\.scenePhase) private var scenePhase
    @State private var destination: NellLogDestination?
    @AppStorage(NellAIConnection.monthlyBudgetKey) private var budget = NellAIConnection.defaultBudgetCents
    @AppStorage(NellAIConnection.consentKey) private var aiConsentData = Data()

    init(sharedEngine: Binding<ChatEngine?>) {
        _sharedEngine = sharedEngine
    }

    private var engine: ChatEngine? { sharedEngine }

    var body: some View {
        Group {
            if let engine {
                conversation(engine)
                    .onAppear { refreshConnection() }
            } else {
                Color.clear
            }
        }
        .navigationTitle("Nell")
        .navigationDestination(item: $destination) { route in
            route.screen
                .environment(\.nellManualEntryOnly, true)
                .toolbar(.visible, for: .navigationBar)
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if sharedEngine == nil {
                sharedEngine = ChatEngine(modelContext: modelContext)
            }
        }
        .onChange(of: aiConsentData) { refreshConnection() }
        .onChange(of: budget) { refreshConnection() }
        .onChange(of: scenePhase) {
            if scenePhase == .active { refreshConnection() }
        }
    }

    private func refreshConnection() {
        engine?.refreshAvailability()
        #if DEBUG
        engine?.monitorConnectivity()
        #endif
    }

    private func conversation(_ engine: ChatEngine) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let grant = engine.availability.grant {
                        if engine.items.isEmpty {
                            ChatEmptyState(grant: grant) { suggestion in
                                engine.send(suggestion, to: grant)
                            }
                        }
                    } else {
                        NellOfflineActions(availability: engine.availability, hasDraft: !engine.draft.isEmpty) {
                            destination = $0
                        }
                        .id("localActions")
                        if !engine.items.isEmpty {
                            Text("Conversation")
                                .font(Theme.FontToken.sectionTitle)
                                .foregroundStyle(NellPalette.textPrimary)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                    ForEach(engine.items) { item in
                        itemView(item, engine: engine)
                        if engine.contextBreaks.contains(item.id) {
                            Label("Connection or sharing changed. Messages above this line won’t be included in new requests.",
                                  systemImage: "lock.shield")
                                .font(Theme.FontToken.caption)
                                .foregroundStyle(NellPalette.textSecondary)
                                .accessibilityIdentifier("coach.context.boundary")
                        }
                    }
                    if engine.isThinking {
                        NellThinkingIndicator(label: "Thinking…")
                            .padding(.horizontal, 4)
                    }
                    if let error = engine.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.clay)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                }
                .padding(.horizontal, NellLayout.screenPadding)
                .padding(.vertical, Theme.Spacing.xs)
            }
            .task {
                await Task.yield()
                if !Task.isCancelled, !engine.items.isEmpty, engine.availability.grant != nil {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: engine.availability.grant) {
                if engine.availability.grant == nil {
                    proxy.scrollTo("localActions", anchor: .top)
                } else if !engine.items.isEmpty {
                    scrollToLatest(proxy)
                }
            }
            .onChange(of: engine.items.count) {
                if engine.availability.grant != nil { scrollToLatest(proxy) }
            }
            .onChange(of: engine.isThinking) {
                if engine.availability.grant != nil { scrollToLatest(proxy) }
            }
            .safeAreaInset(edge: .bottom) {
                if let grant = engine.availability.grant {
                    composer(engine, grant: grant)
                }
            }
        }
    }

    @ViewBuilder
    private func itemView(_ item: ChatItem, engine: ChatEngine) -> some View {
        switch item {
        case .user(_, let text):
            HStack {
                Spacer(minLength: typeSize.isAccessibilitySize ? 0 : 36)
                Text(text)
                    .font(Theme.FontToken.body)
                    .lineSpacing(3)
                    .padding(.vertical, Theme.Spacing.sm)
                    .padding(.horizontal, 14)
                    .background(Theme.GradientToken.primary(), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                    .foregroundStyle(NellPalette.onPrimary)
            }
        case .assistant(_, let text):
            HStack {
                MarkdownMessageView(markdown: text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, Theme.Spacing.sm)
                    .padding(.horizontal, Theme.Spacing.md)
                    .nellSurface()
                Spacer(minLength: typeSize.isAccessibilitySize ? 0 : 36)
            }
        case .proposal(let proposal):
            ProposalCard(proposal: proposal, engine: engine)
        }
    }

    private func composer(_ engine: ChatEngine, grant: NellAIConsent) -> some View {
        @Bindable var engine = engine
        let disabled = engine.draft.trimmed.isEmpty || engine.isThinking
        return HStack(alignment: .bottom, spacing: Theme.Spacing.xs) {
            TextField("Message Nell", text: $engine.draft, axis: .vertical)
                .lineLimit(1...4)
                .font(Theme.FontToken.body)
                .padding(.vertical, Theme.Spacing.sm)
                .padding(.horizontal, Theme.Spacing.md)
                .frame(minHeight: NellLayout.minimumTouchTarget)
                .accessibilityIdentifier("coach.composer")
                .accessibilityLabel("Message Nell")
                .background(
                    NellPalette.elevatedSurface,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(NellPalette.border, lineWidth: Theme.Border.standard)
                }
                .onSubmit { engine.sendDraft(to: grant) }
            Button {
                engine.sendDraft(to: grant)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(
                        disabled
                            ? NellPalette.textTertiary
                            : NellPalette.primary
                    )
                    .frame(width: NellLayout.minimumTouchTarget, height: NellLayout.minimumTouchTarget)
                    .contentShape(Rectangle())
            }
            .disabled(disabled)
            .accessibilityLabel("Send message to \(grant.provider.name)")
            .accessibilityIdentifier("coach.send")
        }
        .padding(.horizontal, NellLayout.screenPadding)
        .padding(.vertical, Theme.Spacing.xs)
        .background(NellPalette.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(NellPalette.border).frame(height: Theme.Border.standard)
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo("bottom", anchor: .bottom)
        } else {
            withAnimation(.easeOut(duration: Theme.Motion.tabTransition)) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }
}

// MARK: - Empty state

private struct ChatEmptyState: View {
    let grant: NellAIConsent
    let onSelectSuggestion: (String) -> Void

    private var suggestions: [String] {
        var suggestions = [
            "I had two eggs and toast",
            "Did push day — bench 3×8 at 60 kg",
        ]
        if NellCoachToolPolicy.allows("propose_workout_plan", groups: grant.groups) {
            suggestions.append("Build me a 35-minute workout for Home")
        }
        if grant.groups.contains(.summaries) { suggestions.append("How has my week been?") }
        return suggestions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NellCompanionStage(pose: .coaching, size: 136) {
                Text("Tell me what you need")
                    .font(Theme.FontToken.navigationTitle)
                    .foregroundStyle(NellPalette.textPrimary)
            }
            Text("Tap a suggestion to send it to \(grant.provider.name). Chat can include up to four earlier exchanges and their tool results. Older messages stay visible here.")
                .font(.subheadline)
                .foregroundStyle(NellPalette.textSecondary)
                .lineSpacing(3)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        onSelectSuggestion(suggestion)
                    } label: {
                        Label(suggestion, systemImage: "arrow.turn.up.right")
                            .font(.callout.weight(.medium))
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, Theme.Spacing.sm)
                            .padding(.vertical, Theme.Spacing.xs)
                            .frame(maxWidth: .infinity, minHeight: NellLayout.minimumTouchTarget, alignment: .leading)
                            .background(alignment: .trailing) {
                                NellShellPattern(tint: NellPalette.moss).frame(width: 54, height: 40)
                            }
                            .nellGlassCard(radius: Theme.Radius.button, tint: NellPalette.moss, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(NellPalette.moss)
                    .accessibilityHint("Sends this message to \(grant.provider.name)")
                }
            }
        }
        .padding(.top, 12)
    }
}

// MARK: - Proposal cards

private struct ProposalCard: View {
    let proposal: ChatProposal
    let engine: ChatEngine

    @State private var editedPlan: WorkoutPlanProposal?
    @State private var showingPlanEditor = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch proposal.kind {
            case .meal(let meal):
                MealCardContent(meal: meal)
            case .workout(let workout):
                WorkoutCardContent(workout: workout)
            case .workoutPlan(let plan):
                WorkoutPlanCardContent(plan: editedPlan ?? plan)
            }
            Divider()
            footer
        }
        .card()
        .sheet(isPresented: $showingPlanEditor) {
            if let plan = effectivePlan {
                NavigationStack {
                    WorkoutPlanProposalEditorView(initialDraft: plan) { updated in
                        editedPlan = updated
                    }
                }
            }
        }
    }

    private var isWorkoutPlan: Bool {
        if case .workoutPlan = proposal.kind { return true }
        return false
    }

    private var effectivePlan: WorkoutPlanProposal? {
        if let editedPlan { return editedPlan }
        if case .workoutPlan(let plan) = proposal.kind { return plan }
        return nil
    }

    @ViewBuilder
    private var footer: some View {
        switch proposal.status {
        case .pending:
            if isWorkoutPlan {
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        Button {
                            confirmProposal()
                        } label: {
                            Text("Save plan")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.evergreen)

                        Button("Edit") {
                            showingPlanEditor = true
                        }
                        .buttonStyle(.bordered)
                    }

                    Button {
                        engine.discard(proposal)
                    } label: {
                        Text("Discard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                HStack(spacing: 12) {
                    Button {
                        engine.confirm(proposal)
                    } label: {
                        Text("Save")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.evergreen)

                    Button {
                        engine.discard(proposal)
                    } label: {
                        Text("Discard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        case .saved:
            Label(isWorkoutPlan ? "Plan saved" : "Saved", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.moss)
        case .discarded:
            Label("Discarded", systemImage: "xmark.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func confirmProposal() {
        guard proposal.status == .pending else { return }
        guard let editedPlan else {
            engine.confirm(proposal)
            return
        }

        let editedProposal = ChatProposal(kind: .workoutPlan(editedPlan))
        engine.confirm(editedProposal)
        proposal.status = editedProposal.status
    }
}

private struct MealCardContent: View {
    let meal: MealProposal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Meal estimate", systemImage: "fork.knife")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.moss)
            Text(meal.description)
                .font(.headline)

            if let items = meal.items, !items.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        itemRow(item)
                    }
                }
                Divider()
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(totalLine)
                    .font(.subheadline.weight(.medium))
                if let confidence = meal.confidence {
                    Text("· AI confidence \(confidence)")
                        .font(.caption)
                        .foregroundStyle(NellPalette.amberInk)
                }
            }
        }
    }

    private func itemRow(_ item: MealItemBreakdown) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(itemTitle(item))
                    .font(.callout)
                if let macros = NellNutritionMetric.macros(protein: item.proteinGrams,
                    carbs: item.carbsGrams, fat: item.fatGrams) {
                    Text(macros)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let calories = item.calories {
                Text(NellMeasurementFormat.value(Double(calories), unit: "kcal"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func itemTitle(_ item: MealItemBreakdown) -> String {
        var parts = [item.food]
        if let quantity = item.quantity { parts.append(quantity) }
        if let grams = item.grams { parts.append(NellMeasurementFormat.value(grams, unit: "g")) }
        return parts.joined(separator: " · ")
    }

    private var totalLine: String {
        let calories = NellMeasurementFormat.value(meal.calories.map(Double.init), unit: "kcal",
                                                  missing: "Calories unavailable")
        let macros = NellNutritionMetric.macros(protein: meal.proteinGrams,
            carbs: meal.carbsGrams, fat: meal.fatGrams)
        return ["Total", calories, macros].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct WorkoutCardContent: View {
    let workout: WorkoutProposal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Completed workout", systemImage: "figure.strengthtraining.traditional")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.moss)
            Text(workout.type)
                .font(.headline)

            if let detail = detailLine {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let sets = workout.sets, !sets.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(sets.enumerated()), id: \.offset) { _, set in
                        Text(setLine(set))
                            .font(.callout)
                    }
                }
            }
        }
    }

    private var detailLine: String? {
        var parts: [String] = []
        if let effort = workout.perceivedEffort { parts.append("effort \(effort)/10") }
        if let minutes = workout.durationMinutes { parts.append("\(minutes) min") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func setLine(_ set: WorkoutSetProposal) -> String {
        if let weight = set.weightKilograms {
            return "\(set.exercise) — \(set.reps) reps @ \(String(format: "%g", weight)) kg"
        }
        return "\(set.exercise) — \(set.reps) reps"
    }
}

private struct WorkoutPlanCardContent: View {
    let plan: WorkoutPlanProposal

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Future workout plan", systemImage: "list.clipboard")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.moss)

            Text(plan.title)
                .font(.headline)

            if let detailLine {
                Text(detailLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let goal = plan.goal, !goal.isEmpty {
                Text(goal)
                    .font(.subheadline)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 18, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title)
                                .font(.callout.weight(.medium))
                            Text(stepDetail(step))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if let notes = plan.notes, !notes.isEmpty {
                Text(notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
    }

    private var detailLine: String? {
        var parts: [String] = []
        if let minutes = plan.estimatedDurationMinutes { parts.append("\(minutes) min") }
        if let effort = plan.targetEffort { parts.append("effort \(effort)/10") }
        if let location = plan.location { parts.append(location) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func stepDetail(_ step: WorkoutPlanStepProposal) -> String {
        var parts = [stepTypeLabel(step.type)]
        if let sets = step.sets, let reps = step.reps { parts.append("\(sets) × \(reps)") }
        else if let sets = step.sets { parts.append("\(sets) set(s)") }
        else if let reps = step.reps { parts.append("\(reps) reps") }
        if let seconds = step.durationSeconds { parts.append(planDurationLabel(seconds)) }
        if let meters = step.distanceMeters { parts.append(planDistanceLabel(meters)) }
        if let weight = step.targetWeightKilograms { parts.append(String(format: "%g kg", weight)) }
        if let equipment = step.equipment { parts.append(equipment) }
        if let rest = step.restSeconds, rest > 0 { parts.append("rest \(planDurationLabel(rest))") }
        return parts.joined(separator: " · ")
    }

    private func stepTypeLabel(_ raw: String) -> String {
        WorkoutStepType(rawValue: raw)?.displayName ?? "Step"
    }
}

// MARK: - Editable plan proposal

private struct WorkoutPlanProposalEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkoutPlanProposal

    let onSave: (WorkoutPlanProposal) -> Void

    init(initialDraft: WorkoutPlanProposal, onSave: @escaping (WorkoutPlanProposal) -> Void) {
        _draft = State(initialValue: initialDraft)
        self.onSave = onSave
    }

    var body: some View {
        Form {
            Section("Plan") {
                TextField("Title", text: $draft.title)
                TextField("Goal or focus", text: optionalString(\.goal), axis: .vertical)
                    .lineLimit(2...4)
                Stepper(
                    "Estimated duration: \(draft.estimatedDurationMinutes ?? 45) min",
                    value: optionalInt(\.estimatedDurationMinutes, default: 45),
                    in: 5...240,
                    step: 5
                )
                Stepper(
                    "Target effort: \(draft.targetEffort ?? 6)/10",
                    value: optionalInt(\.targetEffort, default: 6),
                    in: 1...10
                )
                TextField("Location", text: optionalString(\.location))
                TextField("Notes", text: optionalString(\.notes), axis: .vertical)
                    .lineLimit(2...5)
            }

            Section {
                ForEach(draft.steps.indices, id: \.self) { index in
                    NavigationLink {
                        WorkoutPlanProposalStepEditor(step: $draft.steps[index])
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(draft.steps[index].title)
                                .font(.headline)
                            Text(proposalStepSummary(draft.steps[index]))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { draft.steps.remove(atOffsets: $0) }
                .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }

                Button {
                    draft.steps.append(Self.newStep())
                } label: {
                    Label("Add step", systemImage: "plus")
                }
            } header: {
                HStack {
                    Text("Ordered steps")
                    Spacer()
                    EditButton()
                }
            } footer: {
                Text("Review every step before saving. You can also edit the saved plan later in Settings.")
            }
        }
        .navigationTitle("Edit plan draft")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    draft.title = draft.title.trimmed
                    onSave(draft)
                    dismiss()
                }
                .disabled(draft.title.trimmed.isEmpty || draft.steps.isEmpty)
            }
        }
    }

    private func optionalString(
        _ keyPath: WritableKeyPath<WorkoutPlanProposal, String?>
    ) -> Binding<String> {
        Binding(
            get: { draft[keyPath: keyPath] ?? "" },
            set: {
                let value = $0.trimmed
                draft[keyPath: keyPath] = value.isEmpty ? nil : value
            }
        )
    }

    private func optionalInt(
        _ keyPath: WritableKeyPath<WorkoutPlanProposal, Int?>,
        default defaultValue: Int
    ) -> Binding<Int> {
        Binding(
            get: { draft[keyPath: keyPath] ?? defaultValue },
            set: { draft[keyPath: keyPath] = $0 }
        )
    }

    private func proposalStepSummary(_ step: WorkoutPlanStepProposal) -> String {
        var parts = [WorkoutStepType(rawValue: step.type)?.displayName ?? "Step"]
        if let sets = step.sets, let reps = step.reps { parts.append("\(sets) × \(reps)") }
        if let seconds = step.durationSeconds { parts.append(planDurationLabel(seconds)) }
        if let equipment = step.equipment { parts.append(equipment) }
        return parts.joined(separator: " · ")
    }

    private static func newStep() -> WorkoutPlanStepProposal {
        WorkoutPlanStepProposal(
            type: WorkoutStepType.exercise.rawValue,
            title: "New exercise",
            instruction: nil,
            sets: 3,
            reps: 8,
            durationSeconds: nil,
            distanceMeters: nil,
            targetWeightKilograms: nil,
            restSeconds: 60,
            side: WorkoutStepSide.none.rawValue,
            equipment: nil,
            notes: nil
        )
    }
}

private struct WorkoutPlanProposalStepEditor: View {
    @Binding var step: WorkoutPlanStepProposal

    private var type: WorkoutStepType {
        WorkoutStepType(rawValue: step.type) ?? .freeform
    }

    var body: some View {
        Form {
            Section("Step") {
                Picker("Type", selection: $step.type) {
                    ForEach(WorkoutStepType.allCases) { type in
                        Label(type.displayName, systemImage: type.systemImage).tag(type.rawValue)
                    }
                }
                TextField("Title", text: $step.title)
                TextField("Instructions", text: optionalString(\.instruction), axis: .vertical)
                    .lineLimit(2...5)
            }

            if type.supportsSets || type.supportsReps {
                Section("Volume") {
                    if type.supportsSets {
                        TextField("Sets", text: optionalIntText(\.sets))
                            .keyboardType(.numberPad)
                    }
                    if type.supportsReps {
                        TextField("Reps", text: optionalIntText(\.reps))
                            .keyboardType(.numberPad)
                    }
                    Picker("Side", selection: optionalSide) {
                        ForEach(WorkoutStepSide.allCases) { side in
                            Text(side.displayName).tag(side.rawValue)
                        }
                    }
                }
            }

            if type.supportsDuration {
                Section("Duration") {
                    TextField("Duration in seconds", text: optionalIntText(\.durationSeconds))
                        .keyboardType(.numberPad)
                }
            }

            if type.supportsDistance {
                Section("Distance") {
                    TextField("Distance in meters", text: optionalDoubleText(\.distanceMeters))
                        .keyboardType(.decimalPad)
                }
            }

            if type.supportsLoad || type.supportsRestAfter {
                Section("Load and recovery") {
                    if type.supportsLoad {
                        TextField("Target weight (kg)", text: optionalDoubleText(\.targetWeightKilograms))
                            .keyboardType(.decimalPad)
                    }
                    if type.supportsRestAfter {
                        TextField("Rest after (seconds)", text: optionalIntText(\.restSeconds))
                            .keyboardType(.numberPad)
                    }
                }
            }

            Section("Equipment and notes") {
                TextField("Equipment", text: optionalString(\.equipment))
                TextField("Notes", text: optionalString(\.notes), axis: .vertical)
                    .lineLimit(2...5)
            }
        }
        .navigationTitle("Edit step")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var optionalSide: Binding<String> {
        Binding(
            get: { step.side ?? WorkoutStepSide.none.rawValue },
            set: { step.side = $0 }
        )
    }

    private func optionalString(
        _ keyPath: WritableKeyPath<WorkoutPlanStepProposal, String?>
    ) -> Binding<String> {
        Binding(
            get: { step[keyPath: keyPath] ?? "" },
            set: {
                let value = $0.trimmed
                step[keyPath: keyPath] = value.isEmpty ? nil : value
            }
        )
    }

    private func optionalIntText(
        _ keyPath: WritableKeyPath<WorkoutPlanStepProposal, Int?>
    ) -> Binding<String> {
        Binding(
            get: { step[keyPath: keyPath].map(String.init) ?? "" },
            set: { step[keyPath: keyPath] = Int($0.trimmed) }
        )
    }

    private func optionalDoubleText(
        _ keyPath: WritableKeyPath<WorkoutPlanStepProposal, Double?>
    ) -> Binding<String> {
        Binding(
            get: { step[keyPath: keyPath].map { String(format: "%g", $0) } ?? "" },
            set: {
                let normalized = $0.replacingOccurrences(of: ",", with: ".").trimmed
                step[keyPath: keyPath] = Double(normalized)
            }
        )
    }
}

private func planDurationLabel(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds) sec" }
    let minutes = seconds / 60
    let remainder = seconds % 60
    return remainder == 0 ? "\(minutes) min" : "\(minutes)m \(remainder)s"
}

private func planDistanceLabel(_ meters: Double) -> String {
    meters >= 1_000
        ? String(format: "%.1f km", meters / 1_000)
        : String(format: "%g m", meters)
}

#Preview {
    NavigationStack { ChatView(sharedEngine: .constant(nil)) }
        .modelContainer(PersistenceController.preview.container)
}
