import SwiftData
import SwiftUI
import UIKit

/// Editable meal draft. Natural-language estimation uses the lightweight one-shot
/// model and never saves until the user reviews the result.
struct MealEntryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.nellManualEntryOnly) private var manualOnly
    @Query(sort: \Meal.timestamp, order: .reverse) private var meals: [Meal]

    @State private var text: String
    @State private var timestamp: Date
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var isEstimating = false
    @State private var estimateNote: String?
    @State private var estimateError: String?
    @State private var estimatedDescription: String?
    @State private var saveError: String?
    @State private var savedMessage: String?

    private var numbers: Result<NellMealDraftNumbers, Error> {
        Result { try NellMealDraftNumbers(calories: calories, protein: protein, carbs: carbs, fat: fat) }
    }

    private var validationMessage: String? {
        guard case .failure(let error) = numbers else { return nil }
        return error.localizedDescription
    }

    private var estimateNeedsReview: Bool {
        guard let estimatedDescription else { return false }
        return estimatedDescription != text.trimmed
    }

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }
    private var hasKey: Bool { !manualOnly && NellAIConnection.active != nil }

    init(initialText: String = "", initialDate: Date = .now, repeating: NellMealRepeatDraft? = nil) {
        _text = State(initialValue: repeating?.description ?? initialText)
        _timestamp = State(initialValue: min(initialDate, .now))
        if let repeating {
            _calories = State(initialValue: repeating.calories)
            _protein = State(initialValue: repeating.protein)
            _carbs = State(initialValue: repeating.carbs)
            _fat = State(initialValue: repeating.fat)
            _estimateNote = State(initialValue: "Copied from a previous meal; review portions and values before saving.")
            _estimatedDescription = State(initialValue: repeating.description.trimmed)
        }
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
                    DatePicker("Meal date and time", selection: $timestamp, in: ...Date.now,
                               displayedComponents: [.date, .hourAndMinute])
                        .accessibilityIdentifier("meal.date")
                    Divider()
                    NellTextField(
                        title: "What did you have?",
                        text: $text,
                        prompt: "e.g. 150 g cooked chicken, 200 g rice, 1 tsp oil",
                        axis: .vertical,
                        lineLimit: 2...6
                    )

                    NellMealPortionGuide()

                    if !manualOnly {
                        Button(action: estimateWithAI) {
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
                        .disabled(text.trimmed.isEmpty || isEstimating || !hasKey)

                        if !hasKey {
                            Label(
                                "Coach connection is required only for estimation. Manual logging still works.",
                                systemImage: "key"
                            )
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                            NavigationLink("Open connection settings") { SettingsView() }
                                .font(Theme.FontToken.secondaryBody.weight(.semibold))
                        }
                    }

                    if let estimateNote {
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
                    numberField("Calories", unit: "kcal", text: $calories, keyboard: .numberPad)
                    Divider()
                    numberField("Protein", unit: "g", text: $protein, keyboard: .decimalPad)
                    Divider()
                    numberField("Carbohydrates", unit: "g", text: $carbs, keyboard: .decimalPad)
                    Divider()
                    numberField("Fat", unit: "g", text: $fat, keyboard: .decimalPad)
                }
            }

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.circle")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.destructive)
            }

            if estimateNeedsReview {
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Text("Meal description changed")
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("The previous estimate may no longer apply. Estimate again, or review and keep the numbers as your own entry.")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                        Button("Keep reviewed values") {
                            estimatedDescription = nil
                            estimateNote = nil
                        }
                        .buttonStyle(.nellSecondary)
                    }
                }
            }

            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.destructive)
            }

            Button("Save meal", action: addMeal)
                .buttonStyle(.nellPrimary)
                .disabled(text.trimmed.isEmpty || validationMessage != nil || estimateNeedsReview || isEstimating)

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
    }

    private func numberField(
        _ title: String,
        unit: String,
        text: Binding<String>,
        keyboard: UIKeyboardType
    ) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(title)
                .font(Theme.FontToken.body)
                .foregroundStyle(NellPalette.textPrimary)
            Spacer()
            TextField("Optional", text: text)
                .keyboardType(keyboard)
                .accessibilityLabel("\(title), \(unit)")
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
            Text(unit)
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textTertiary)
                .frame(width: 34, alignment: .leading)
        }
        .frame(minHeight: NellLayout.minimumTouchTarget)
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
                Text("\(calories) kcal")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
        .padding(Theme.Spacing.md)
    }

    private func estimateWithAI() {
        guard hasKey, !isEstimating else { return }
        let description = text.trimmed
        guard !description.isEmpty else { return }
        let originalNumbers = [calories, protein, carbs, fat]

        estimateError = nil
        saveError = nil
        savedMessage = nil
        isEstimating = true
        Task { @MainActor in
            defer { isEstimating = false }
            do {
                let estimate = try await AIClientFactory.makeDefault().parseMeal(text: description)
                guard text.trimmed == description, [calories, protein, carbs, fat] == originalNumbers else {
                    estimateError = "Your draft changed during estimation. No values were overwritten."
                    return
                }
                guard NellMealRepeatDraft.validNutrition(calories: estimate.calories,
                       grams: [estimate.proteinGrams, estimate.carbsGrams, estimate.fatGrams]) else {
                    estimateError = "The estimate returned invalid nutrition values."
                    return
                }
                let values = [String(estimate.calories), NellMealRepeatDraft.gramText(estimate.proteinGrams),
                              NellMealRepeatDraft.gramText(estimate.carbsGrams), NellMealRepeatDraft.gramText(estimate.fatGrams)]
                _ = try NellMealDraftNumbers(calories: values[0], protein: values[1], carbs: values[2], fat: values[3])
                calories = values[0]
                protein = values[1]
                carbs = values[2]
                fat = values[3]
                estimateNote = estimate.uncertaintyNote
                estimatedDescription = description
            } catch let error as NellMealDraftNumberError {
                estimateError = "The estimate returned invalid values. \(error.localizedDescription)"
            } catch {
                estimateError = AIErrorMessage.describe(error, operation: "meal estimate")
            }
        }
    }

    private func addMeal() {
        let description = text.trimmed
        guard !description.isEmpty, !isEstimating, !estimateNeedsReview,
              case .success(let parsed) = numbers else { return }

        guard timestamp <= Date.now else {
            saveError = "The meal date cannot be in the future."
            return
        }
        let meal = Meal(timestamp: timestamp, rawText: description)
        meal.calories = parsed.calories
        meal.proteinGrams = parsed.protein
        meal.carbsGrams = parsed.carbs
        meal.fatGrams = parsed.fat
        meal.uncertaintyNote = estimateNote
        saveError = nil

        do {
            try repo.addMealChecked(meal)
        } catch {
            saveError = "Could not save this meal. Your draft is still here; please try again."
            return
        }

        savedMessage = "\(description) was saved on this device."
        text = ""
        if Calendar.current.isDateInToday(timestamp) { timestamp = .now }
        calories = ""
        protein = ""
        carbs = ""
        fat = ""
        estimateNote = nil
        estimatedDescription = nil
        estimateError = nil
    }
}

#Preview {
    NavigationStack { MealEntryView(initialText: "Greek yoghurt, berries and oats") }
        .modelContainer(PersistenceController.preview.container)
}
