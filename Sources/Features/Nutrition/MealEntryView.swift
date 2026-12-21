import SwiftData
import SwiftUI
import UIKit

/// Editable meal draft. Natural-language estimation uses the lightweight one-shot
/// model and never saves until the user reviews the result.
struct MealEntryView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var modelContext
    @Environment(\.nellManualEntryOnly) private var manualOnly
    @Query(sort: \Meal.timestamp, order: .reverse) private var meals: [Meal]

    private let onSaved: () -> Void
    @State private var draft: NellMealLogDraft
    @State private var originalDate: Date
    @State private var submission = NellManualSave()
    @State private var showingConnection = false
    @State private var confirmEstimate = false
    @State private var isEstimating = false
    @State private var estimateError: String?
    @State private var savedMessage: String?

    private var validationMessage: String? {
        do {
            _ = try draft.numbers()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }
    private var hasKey: Bool { !manualOnly && NellAIConnection.active != nil }

    init(initialText: String = "", initialDate: Date = .now, repeating: NellMealRepeatDraft? = nil,
         onSaved: @escaping () -> Void = {}) {
        self.onSaved = onSaved
        let date = min(initialDate, .now)
        _originalDate = State(initialValue: date)
        var initial = NellMealLogDraft(text: initialText, timestamp: date)
        if let repeating {
            initial.text = repeating.description
            initial.calories = repeating.calories
            initial.protein = repeating.protein
            initial.carbs = repeating.carbs
            initial.fat = repeating.fat
            initial.estimateNote = "Values copied from a previous meal. Portions and estimates may differ."
            initial.estimatedDescription = repeating.description.trimmed
        }
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NellScreen {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Log a Meal")
                    .font(Theme.FontToken.largeScreenTitle)
                    .foregroundStyle(NellPalette.textPrimary)
                Text(manualOnly
                    ? "Describe your meal and add any nutrition values you know."
                    : "Describe it naturally, then review every estimate before saving.")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)
            }

            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    DatePicker("Meal date and time", selection: $draft.timestamp, in: ...Date.now,
                               displayedComponents: [.date, .hourAndMinute])
                        .accessibilityIdentifier("meal.date")
                    Divider()
                    NellTextField(
                        title: "What did you have?",
                        text: $draft.text,
                        prompt: "e.g. 150 g cooked chicken, 200 g rice, 1 tsp oil",
                        axis: .vertical,
                        lineLimit: 2...6
                    )

                    NellMealPortionGuide()

                    if !manualOnly {
                        Button {
                            if draft.hasNumbers { confirmEstimate = true } else { estimateWithAI() }
                        } label: {
                            if isEstimating {
                                HStack(spacing: Theme.Spacing.xs) {
                                    ProgressView().tint(NellPalette.primary)
                                    Text("Estimating…")
                                }
                            } else {
                                Label("Estimate with AI", systemImage: "sparkles")
                            }
                        }
                        .buttonStyle(.nellSecondary)
                        .disabled(draft.text.trimmed.isEmpty || isEstimating || !hasKey)
                        .confirmationDialog("Replace the current nutrition values with a new estimate?",
                                            isPresented: $confirmEstimate, titleVisibility: .visible) {
                            Button("Replace with estimate", action: estimateWithAI)
                            Button("Keep editing", role: .cancel) {}
                        }

                        if !hasKey {
                            Label(
                                "Coach connection is required only for estimation. Manual logging still works.",
                                systemImage: "key"
                            )
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                            Button("Open connection settings") { showingConnection = true }
                                .font(Theme.FontToken.secondaryBody.weight(.semibold))
                                .frame(minHeight: NellLayout.minimumTouchTarget)
                        }
                    }

                    if let estimateNote = draft.estimateNote {
                        Label(estimateNote, systemImage: "info.circle")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.warning)
                    }
                    if let estimateError {
                        Label(estimateError, systemImage: "exclamationmark.triangle")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.destructive)
                    }
                }
            }

            NellSectionHeader(
                title: manualOnly ? "Nutrition" : "Editable estimate",
                subtitle: "Leave any value blank when it is unknown."
            )

            NellCard {
                VStack(spacing: Theme.Spacing.sm) {
                    numberField("Calories", unit: "kcal", text: $draft.calories, keyboard: .numberPad)
                    Divider()
                    numberField("Protein", unit: "g", text: $draft.protein, keyboard: .decimalPad)
                    Divider()
                    numberField("Carbohydrates", unit: "g", text: $draft.carbs, keyboard: .decimalPad)
                    Divider()
                    numberField("Fat", unit: "g", text: $draft.fat, keyboard: .decimalPad)
                }
            }

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.circle")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.destructive)
            }

            if draft.estimateNeedsReview {
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Text("Meal description changed")
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("The previous estimate may no longer apply. Estimate again, or review and keep the numbers as your own entry.")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                        Button("Keep reviewed values") {
                            draft.estimatedDescription = nil
                            draft.estimateNote = "Values reviewed after the meal description changed."
                        }
                        .buttonStyle(.nellSecondary)
                    }
                }
            }

            Button("Save meal", action: addMeal)
                .buttonStyle(.nellPrimary)
                .disabled(submission.blocked || draft.text.trimmed.isEmpty || validationMessage != nil || draft.estimateNeedsReview || isEstimating)

            if let savedMessage {
                NellConfirmationCard(title: "Meal logged", message: savedMessage)
            }

            if !meals.isEmpty {
                NellSectionHeader(title: "Recent meals")
                NellCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(meals.prefix(5).enumerated()), id: \.offset) { index, meal in
                            mealRow(meal)
                            if index < min(meals.count, 5) - 1 {
                                Divider().padding(.leading, Theme.Spacing.md)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Meal")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showingConnection) {
            NavigationStack {
                NellAIConnectionView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showingConnection = false }
                        }
                    }
            }
        }
        .protectDraft(draft.hasInput || draft.timestamp != originalDate, message: submission.message)
        .onChange(of: draft) { _, value in
            submission.clearMessage()
            if submission.saved && (value.hasInput || value.timestamp != originalDate) {
                submission = NellManualSave()
                savedMessage = nil
            }
        }
    }

    private func numberField(
        _ title: String,
        unit: String,
        text: Binding<String>,
        keyboard: UIKeyboardType
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.xs))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.sm))
        return layout {
            Text(title)
                .font(Theme.FontToken.body)
                .foregroundStyle(NellPalette.textPrimary)
            HStack {
                TextField("Optional", text: text)
                    .keyboardType(keyboard)
                    .accessibilityLabel("\(title), \(unit)")
                    .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    .frame(minHeight: NellLayout.minimumTouchTarget)
                Text(unit)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
    }

    private func mealRow(_ meal: Meal) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.sm) {
            Circle()
                .fill(NellPalette.nutrition)
                .frame(width: 9, height: 9)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(meal.rawText)
                    .font(Theme.FontToken.body)
                    .foregroundStyle(NellPalette.textPrimary)
                    .lineLimit(2)
                Text(meal.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textTertiary)
            }
            Spacer(minLength: Theme.Spacing.xs)
            if let calories = meal.calories {
                Text(NellMeasurementFormat.value(Double(calories), unit: "kcal"))
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
        .padding(Theme.Spacing.md)
    }

    private func estimateWithAI() {
        guard hasKey, !isEstimating else { return }
        let description = draft.text.trimmed
        guard !description.isEmpty else { return }
        let original = draft

        estimateError = nil
        savedMessage = nil
        isEstimating = true
        Task { @MainActor in
            defer { isEstimating = false }
            do {
                let estimate = try await AIClientFactory.makeDefault().parseMeal(text: description)
                try draft.apply(estimate, requestedFor: original)
            } catch let problem as NellDraftError {
                estimateError = problem.message
            } catch {
                estimateError = AIErrorMessage.describe(error, operation: "meal estimate")
            }
        }
    }

    private func addMeal() {
        let description = draft.text.trimmed
        guard !isEstimating, !draft.estimateNeedsReview else { return }
        guard submission.submit({ try repo.addMealChecked(draft.record()) }) else { return }
        onSaved()
        savedMessage = "\(description) was saved on this device."
        originalDate = Calendar.current.isDateInToday(draft.timestamp) ? .now : draft.timestamp
        draft = NellMealLogDraft(timestamp: originalDate)
        estimateError = nil
    }
}

#Preview {
    NavigationStack { MealEntryView(initialText: "Greek yoghurt, berries and oats") }
        .modelContainer(PersistenceController.preview.container)
}
