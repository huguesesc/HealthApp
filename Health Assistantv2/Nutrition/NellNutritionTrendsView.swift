import SwiftData
import SwiftUI

struct NellNutritionTargetsCard: View {
    let day: NellNutritionDay
    let targets: NellNutritionTargets

    var body: some View {
        NellCard {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Personal targets", systemImage: "target")
                        .font(Theme.FontToken.cardTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                    Spacer()
                    NavigationLink(targets.isEmpty ? "Set" : "Edit") {
                        NellNutritionTargetsView()
                    }
                    .font(Theme.FontToken.secondaryBody.weight(.semibold))
                    .accessibilityIdentifier("nutrition.targets")
                    .accessibilityLabel("Edit nutrition targets")
                }
                if targets.isEmpty {
                    Text("Optional daily reference values you choose yourself. Nell does not assign calorie or macro goals automatically.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                } else {
                    if let target = targets.calories {
                        targetRow("Calories", metric: day.calories, target: Double(target), unit: "kcal", tint: NellPalette.amberInk)
                    }
                    if let target = targets.protein {
                        targetRow("Protein", metric: day.protein, target: target, unit: "g", tint: NellPalette.nutrition)
                    }
                    if let target = targets.carbs {
                        targetRow("Carbohydrates", metric: day.carbs, target: target, unit: "g", tint: NellPalette.primary)
                    }
                    if let target = targets.fat {
                        targetRow("Fat", metric: day.fat, target: target, unit: "g", tint: NellPalette.sleep)
                    }
                    Text("Compared with your current personal targets. Missing or unlogged food is not included; this is not an assessment of goal adherence.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
        }
    }

    private func targetRow(_ label: String, metric: NellNutritionMetric, target: Double, unit: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(label).font(Theme.FontToken.secondaryBody.weight(.semibold))
            Text("\(metric.formatted(unit: unit)) / \(NellNutritionMetric([target]).formatted(unit: unit))")
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
            if let value = metric.total {
                ProgressView(value: min(value / target, 1))
                    .progressViewStyle(NellBarStyle(tint: tint))
                    .accessibilityLabel("Recorded \(label) relative to your target")
                    .accessibilityValue("\(metric.formatted(unit: unit)) of \(NellNutritionMetric([target]).formatted(unit: unit))")
            }
            Text(metric.coverageLabel)
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }
}

struct NellNutritionTargetsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var initialized = false
    @State private var error: String?

    private var parsed: Result<NellNutritionTargets, Error> {
        Result { try NellNutritionTargets(calories: calories, protein: protein, carbs: carbs, fat: fat) }
    }

    var body: some View {
        NellScreen {
            NellSectionHeader(title: "Daily nutrition targets", subtitle: "Set your own reference values, or leave them blank. These are not medical recommendations.")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    NellTextField(title: "Calories (kcal)", text: $calories, prompt: "Optional")
                        .keyboardType(.numberPad)
                    NellTextField(title: "Protein (g)", text: $protein, prompt: "Optional")
                        .keyboardType(.decimalPad)
                    NellTextField(title: "Carbohydrates (g)", text: $carbs, prompt: "Optional")
                        .keyboardType(.decimalPad)
                    NellTextField(title: "Fat (g)", text: $fat, prompt: "Optional")
                        .keyboardType(.decimalPad)
                }
            }
            if case .failure(let validation) = parsed {
                Text(validation.localizedDescription)
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.destructive)
            }
            if let error {
                Text(error).foregroundStyle(NellPalette.destructive)
            }
            Button("Save targets", action: save)
                .buttonStyle(.nellPrimary)
                .disabled((try? parsed.get()) == nil)
                .accessibilityIdentifier("nutrition.targets.save")
            Button("Clear all targets") {
                calories = ""; protein = ""; carbs = ""; fat = ""
            }
            .buttonStyle(.nellSecondary)
        }
        .navigationTitle("Nutrition targets")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            let current = HealthDataRepository(context: modelContext).existingProfile()?.nutritionTargets ?? NellNutritionTargets()
            calories = current.calories.map(String.init) ?? ""
            protein = NellMealRepeatDraft.gramText(current.protein)
            carbs = NellMealRepeatDraft.gramText(current.carbs)
            fat = NellMealRepeatDraft.gramText(current.fat)
        }
    }

    private func save() {
        do {
            try HealthDataRepository(context: modelContext).saveNutritionTargets(parsed.get())
            dismiss()
        } catch {
            self.error = "Could not save targets. Your choices are still here."
        }
    }
}

private enum NellTrendMetric: String, CaseIterable, Identifiable {
    case calories = "Calories", protein = "Protein", carbs = "Carbs", fat = "Fat"
    var id: String { rawValue }
    var unit: String { self == .calories ? "kcal" : "g" }
    var tint: Color {
        switch self {
        case .calories: NellPalette.amberInk
        case .protein: NellPalette.nutrition
        case .carbs: NellPalette.primary
        case .fat: NellPalette.sleep
        }
    }

    func value(in day: NellNutritionDay) -> NellNutritionMetric {
        switch self {
        case .calories: day.calories
        case .protein: day.protein
        case .carbs: day.carbs
        case .fat: day.fat
        }
    }
}

struct NellNutritionWeekView: View {
    @Query(sort: \Meal.timestamp, order: .reverse) private var meals: [Meal]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var endDate: Date
    @State private var metric: NellTrendMetric = .calories

    init(endingOn: Date = .now) { _endDate = State(initialValue: endingOn) }

    var body: some View {
        let days = NellNutritionDay.lastSeven(samples: meals.map { NellNutritionSample(meal: $0) }, endingOn: endDate)
        let values = days.map { metric.value(in: $0) }
        let maximum = values.compactMap(\.total).max() ?? 0
        let totals = NellNutritionMetric(values.map(\.total))
        NellScreen {
            NellCompanionStage(pose: .nutrition, size: 82, tint: metric.tint) {
                NellSectionHeader(title: "7-day nutrition", subtitle: "Understand what you recorded over time, without assuming complete intake.")
            }
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    DatePicker("Week ending", selection: $endDate, in: ...Date.now, displayedComponents: .date)
                    if typeSize >= .xLarge {
                        nutrientPicker.pickerStyle(.menu)
                    } else {
                        NellMetricSegments(label: "Nutrient", values: NellTrendMetric.allCases,
                                           selection: $metric, tint: metric.tint)
                    }
                    NellAdaptiveRow {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            Text(totals.formatted(unit: metric.unit))
                                .font(Theme.FontToken.metric)
                                .foregroundStyle(NellPalette.textPrimary)
                            Text("Recorded \(metric.rawValue.lowercased()) across \(totals.recordedCount) of 7 days")
                                .font(Theme.FontToken.secondaryBody)
                                .foregroundStyle(NellPalette.textSecondary)
                        }
                        Spacer(minLength: 0)
                        NellProgressRing(progress: Double(totals.recordedCount) / 7,
                                         lineWidth: 5, tint: metric.tint,
                                         centreText: "\(totals.recordedCount)/7")
                            .frame(width: 58, height: 58)
                            .accessibilityHidden(true)
                    }
                    Divider()
                    ForEach(days) { day in
                        trendRow(day: day, value: metric.value(in: day), maximum: maximum)
                    }
                }
            }
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Logging coverage").font(Theme.FontToken.cardTitle)
                    Text("\(days.filter { $0.mealCount > 0 }.count) of 7 days with meals · \(days.reduce(0) { $0 + $1.mealCount }) meals")
                        .font(Theme.FontToken.secondaryBody)
                    Text("A missing day is unknown, not zero intake. Bars compare recorded values only; they are not scores.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
        }
        .navigationTitle("Nutrition trends")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var nutrientPicker: some View {
        Picker("Nutrient", selection: $metric) {
            ForEach(NellTrendMetric.allCases) { value in
                Text(value.rawValue).tag(value)
            }
        }
    }

    private func trendRow(day: NellNutritionDay, value: NellNutritionMetric, maximum: Double) -> some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs))
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            layout {
                Text(day.date, format: .dateTime.weekday(.abbreviated).day())
                    .font(Theme.FontToken.secondaryBody.weight(.semibold))
                    .foregroundStyle(NellPalette.textPrimary)
                    .accessibilityLabel(Text(day.date, format: .dateTime.weekday(.wide).month(.wide).day()))
                Text(value.coverageLabel)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textTertiary)
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                Text(value.formatted(unit: metric.unit))
                    .font(Theme.FontToken.secondaryBody.weight(.semibold).monospacedDigit())
                    .foregroundStyle(value.total == nil ? NellPalette.textTertiary : metric.tint)
            }
            if let total = value.total {
                ProgressView(value: maximum > 0 ? total / maximum : 0)
                    .progressViewStyle(NellBarStyle(tint: metric.tint))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
