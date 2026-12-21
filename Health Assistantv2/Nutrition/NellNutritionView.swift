import SwiftData
import SwiftUI

struct NellNutritionView: View {
    @Query(sort: \Meal.timestamp, order: .reverse) private var meals: [Meal]
    @Query(sort: \HealthProfile.createdAt, order: .forward) private var profiles: [HealthProfile]
    @State private var showingMealEntry = false
    @State private var reference = Date.now
    @State private var selection = NellDiarySelection()

    private var selectedDate: Date {
        get { selection.date(now: reference, calendar: .current) }
        nonmutating set { selection.select(newValue, now: reference, calendar: .current) }
    }

    private var dayRange: Range<Date> {
        Calendar.current.reportingRange(endingOn: selectedDate) ?? (selectedDate..<selectedDate)
    }

    private var isToday: Bool { Calendar.current.isDate(selectedDate, inSameDayAs: reference) }
    private var targets: NellNutritionTargets { profiles.first?.nutritionTargets ?? NellNutritionTargets() }

    var body: some View {
        NellScreen {
            header
            dateSelector
            summary
            NellNutritionTargetsCard(day: daySummary, targets: targets)
            mealTimeline
            NavigationLink {
                NellNutritionWeekView(endingOn: selectedDate)
            } label: {
                Label("7-day nutrition trends", systemImage: "chart.bar.xaxis")
            }
            .buttonStyle(.nellSecondary)
            .accessibilityIdentifier("nutrition.week")
            NavigationLink {
                NellPDFReportView(kind: .nutrition)
            } label: {
                Label("Nutrition PDF report", systemImage: "doc.richtext")
            }
            .buttonStyle(.nellSecondary)
            .accessibilityIdentifier("nutrition.report")
            recentHistory
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NellSettingsLogoButton()
            }
        }
        .refreshCalendarDate($reference)
        .sheet(isPresented: $showingMealEntry) {
            NavigationStack { MealEntryView(initialDate: isToday ? .now : selectedDate) }
        }
    }

    private var header: some View {
        NellAdaptiveRow(spacing: Theme.Spacing.xs) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Nutrition")
                    .font(Theme.FontToken.largeScreenTitle)
                    .foregroundStyle(NellPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                Text("Food diary and daily targets")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)
            }

            Spacer(minLength: 0)
            NellPortrait(pose: .nutrition, size: 84)

            Button {
                showingMealEntry = true
            } label: {
                Label("Log Meal", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .frame(width: NellLayout.minimumTouchTarget, height: NellLayout.minimumTouchTarget)
                    .background(Theme.GradientToken.primary(), in: Circle())
                    .foregroundStyle(NellPalette.onPrimary)
                    .padding(4)
                    .nellGlassPill(interactive: true)
            }
            .accessibilityLabel("Log a meal")
            .accessibilityIdentifier("nutrition.logMeal")
        }
        .padding(Theme.Spacing.sm)
        .nellGlassHero(tint: NellPalette.nutrition)
    }

    private var dateSelector: some View {
        VStack(spacing: Theme.Spacing.xs) {
            HStack(spacing: 0) {
                Button { moveDay(-1) } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous day")
                Spacer(minLength: 0)
                DatePicker("Diary date", selection: Binding(
                    get: { selectedDate }, set: { selectedDate = $0 }
                ), in: ...Date.now, displayedComponents: .date)
                    .labelsHidden()
                    .accessibilityIdentifier("nutrition.date")
                Spacer(minLength: 0)
                Button { moveDay(1) } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 44, height: 44)
                }
                .disabled(isToday)
                .accessibilityLabel("Next day")
            }
            .tint(NellPalette.primary)
            if !isToday {
                Button("Back to today") { selectedDate = .now }
                    .font(Theme.FontToken.secondaryBody.weight(.semibold))
            }
        }
        .padding(.horizontal, Theme.Spacing.xs)
        .padding(.vertical, 4)
        .nellGlassCard(radius: NellLayout.featuredRadius)
    }

    private func moveDay(_ offset: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) else { return }
        selectedDate = min(next, .now)
    }

    private var daySummary: NellNutritionDay {
        NellNutritionDay(date: selectedDate, samples: mealsToday.map { NellNutritionSample(meal: $0) })
    }

    private var summary: some View {
        let day = daySummary
        let calories = day.calories
        let protein = day.protein
        let carbs = day.carbs
        let fat = day.fat

        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(
                title: isToday ? "Today's Summary" : "Day summary",
                subtitle: day.recordedMealsLabel
            )

            NellMetricRow {
                metricTile("Calories", metric: calories, unit: "kcal", symbol: "flame", tint: NellPalette.amberInk)
                metricTile("Protein", metric: protein, unit: "g", symbol: "circle.hexagongrid", tint: NellPalette.nutrition)
            }
            NellMetricRow {
                metricTile("Carbs", metric: carbs, unit: "g", symbol: "leaf", tint: NellPalette.primary)
                metricTile("Fat", metric: fat, unit: "g", symbol: "drop", tint: NellPalette.sleep)
            }

            Text("Totals include only recorded values and may be incomplete. An unknown value is not zero.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textTertiary)
        }
    }

    private func metricTile(
        _ title: String,
        metric: NellNutritionMetric,
        unit: String,
        symbol: String,
        tint: Color
    ) -> some View {
        NellMetricTile(
            title: title,
            value: metric.formatted(unit: unit),
            detail: metric.coverageLabel,
            systemImage: symbol,
            tint: tint
        )
    }

    @ViewBuilder
    private var mealTimeline: some View {
        NellSectionHeader(title: isToday ? "Today's Meals" : "Meals on this day")

        if mealsToday.isEmpty {
            NellEmptyState(
                title: "No meals logged",
                message: "Add a meal manually or ask Nell to prepare an editable estimate.",
                systemImage: "fork.knife",
                actionTitle: "Log a meal"
            ) {
                showingMealEntry = true
            }
        } else {
            NellMealRows(meals: mealsToday)
        }
    }

    @ViewBuilder
    private var recentHistory: some View {
        let range = dayRange
        let earlier = meals.filter { !range.contains($0.timestamp) }
        NellSectionHeader(title: "Other recent entries")

        if earlier.isEmpty {
            Text("Meals from other days will appear here.")
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
        } else {
            NellMealRows(meals: Array(earlier.prefix(8)))
            NavigationLink {
                NellMealHistoryView()
            } label: {
                Label("View all meals", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.nellPrimary)
        }
    }

    private var mealsToday: [Meal] {
        let range = dayRange
        return meals.filter { range.contains($0.timestamp) }
    }
}

/// A single read-only route for both today's records and historical meals.
private struct NellMealRows: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let meals: [Meal]

    var body: some View {
        NellCard(padding: 0) {
            LazyVStack(spacing: 0) {
                ForEach(meals, id: \.persistentModelID) { meal in
                    NavigationLink {
                        NellMealDetailView(meal: meal)
                    } label: {
                        mealRow(meal)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("View the saved meal and nutrition values")

                    if meal.persistentModelID != meals.last?.persistentModelID {
                        Divider().padding(.leading, 64)
                    }
                }
            }
        }
    }

    private func mealRow(_ meal: Meal) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.xs))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.sm))
        return layout {
            NellIconBadge(symbol: "fork.knife", tint: NellPalette.nutrition)

            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(meal.rawText)
                    .font(Theme.FontToken.body)
                    .foregroundStyle(NellPalette.textPrimary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)

                Text(meal.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textTertiary)
            }

            if !typeSize.isAccessibilitySize { Spacer(minLength: Theme.Spacing.xs) }

            Text(NellNutritionMetric([meal.calories.map(Double.init)]).formatted(unit: "kcal"))
                .font(Theme.FontToken.secondaryBody.weight(.semibold).monospacedDigit())
                .foregroundStyle(NellPalette.nutrition)
                .accessibilityLabel(
                    meal.calories.map { $0 >= 0 } == true
                        ? "\(meal.calories ?? 0) kilocalories recorded"
                        : "Calories not recorded"
                )
            if !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(NellPalette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(Theme.Spacing.md)
        .frame(minHeight: NellLayout.minimumTouchTarget)
        .contentShape(Rectangle())
    }
}

private struct NellMealHistoryView: View {
    @Query(sort: \Meal.timestamp, order: .reverse) private var meals: [Meal]

    var body: some View {
        NellScreen {
            if meals.isEmpty {
                NellEmptyState(
                    title: "No meals logged",
                    message: "Your saved meals will appear here.",
                    systemImage: "fork.knife"
                )
            } else {
                NellMealRows(meals: meals)
            }
        }
        .navigationTitle("Meal history")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct NellMealDetailView: View {
    let meal: Meal
    @State private var repeating = false

    private var ingredients: [MealItemBreakdown] {
        guard let json = meal.itemBreakdownJSON else { return [] }
        return (try? JSONDecoder().decode([MealItemBreakdown].self, from: Data(json.utf8))) ?? []
    }

    var body: some View {
        NellScreen {
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(meal.rawText)
                        .font(Theme.FontToken.navigationTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                    Text(meal.timestamp, format: .dateTime.month(.wide).day().year().hour().minute())
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }

            NellSectionHeader(title: "Saved nutrition values")
            NellCard {
                VStack(spacing: Theme.Spacing.sm) {
                    valueRow("Calories", value: meal.calories.map(Double.init), unit: "kcal")
                    Divider()
                    valueRow("Protein", value: meal.proteinGrams, unit: "g")
                    Divider()
                    valueRow("Carbohydrates", value: meal.carbsGrams, unit: "g")
                    Divider()
                    valueRow("Fat", value: meal.fatGrams, unit: "g")
                }
            }

            if !ingredients.isEmpty {
                NellSectionHeader(title: "Estimated ingredient breakdown", subtitle: "Original AI portion assumptions, not verified measurements.")
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        ForEach(Array(ingredients.enumerated()), id: \.offset) { index, ingredient in
                            if index > 0 { Divider() }
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                    Text(ingredient.food).font(Theme.FontToken.cardTitle)
                                    if let quantity = ingredient.quantity {
                                        Text(quantity).font(Theme.FontToken.caption)
                                            .foregroundStyle(NellPalette.textSecondary)
                                    }
                                    if let macros = NellNutritionMetric.macros(protein: ingredient.proteinGrams,
                                        carbs: ingredient.carbsGrams, fat: ingredient.fatGrams) {
                                        Text(macros).font(Theme.FontToken.caption)
                                            .foregroundStyle(NellPalette.textSecondary)
                                    }
                                    if let grams = ingredient.grams, grams.isFinite, grams >= 0 {
                                        Text(NellNutritionMetric([grams]).formatted(unit: "g"))
                                            .font(Theme.FontToken.caption)
                                            .foregroundStyle(NellPalette.textSecondary)
                                    }
                                }
                                Spacer()
                                Text(NellNutritionMetric([ingredient.calories.map(Double.init)]).formatted(unit: "kcal"))
                                    .font(Theme.FontToken.secondaryBody)
                                    .foregroundStyle(NellPalette.textSecondary)
                            }
                        }
                    }
                }
            }

            Button { repeating = true } label: {
                Label("Log this meal again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.nellPrimary)
            .accessibilityIdentifier("nutrition.repeat")

            if let note = meal.uncertaintyNote, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NellSectionHeader(title: "Estimate note")
                NellCard {
                    Text(note)
                        .font(Theme.FontToken.body)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }

            Text("Values may include estimates. Missing values were not recorded.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        }
        .navigationTitle("Meal details")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $repeating) {
            NavigationStack { MealEntryView(repeating: NellMealRepeatDraft(meal: meal)) }
        }
    }

    private func valueRow(_ title: String, value: Double?, unit: String) -> some View {
        let metric = NellNutritionMetric([value])
        return LabeledContent(title) {
            Text(metric.formatted(unit: unit, missing: "Not recorded"))
                .foregroundStyle(NellPalette.textSecondary)
        }
        .font(Theme.FontToken.body)
        .foregroundStyle(NellPalette.textPrimary)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { NellNutritionView() }
        .modelContainer(PersistenceController.preview.container)
}
