import SwiftData
import SwiftUI

struct NellNutritionView: View {
    @Query(sort: \Meal.timestamp, order: .reverse) private var meals: [Meal]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showingMealEntry = false

    var body: some View {
        NellScreen {
            header
            summary
            mealTimeline
            recentHistory
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NellSettingsLogoButton()
            }
        }
        .sheet(isPresented: $showingMealEntry) {
            NavigationStack { MealEntryView() }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Nutrition")
                    .font(Theme.FontToken.largeScreenTitle)
                    .foregroundStyle(NellPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                Text("Food and macro tracking based only on what you log.")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)
            }

            Spacer()

            Button {
                showingMealEntry = true
            } label: {
                Label("Log Meal", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .frame(width: NellLayout.minimumTouchTarget, height: NellLayout.minimumTouchTarget)
                    .background(NellPalette.primary, in: Circle())
                    .foregroundStyle(NellPalette.onPrimary)
            }
            .accessibilityLabel("Log a meal")
        }
    }

    private var summary: some View {
        let today = mealsToday
        let calories = NellNutritionMetric(today.map { $0.calories.map(Double.init) })
        let protein = NellNutritionMetric(today.map(\.proteinGrams))
        let carbs = NellNutritionMetric(today.map(\.carbsGrams))
        let fat = NellNutritionMetric(today.map(\.fatGrams))
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible()), GridItem(.flexible())]

        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(
                title: "Today's Summary",
                subtitle: today.isEmpty
                    ? "No meals logged today."
                    : "Recorded values from \(today.count) logged \(today.count == 1 ? "meal" : "meals")."
            )

            LazyVGrid(columns: columns, spacing: Theme.Spacing.sm) {
                metricTile("Calories", metric: calories, unit: "kcal", symbol: "flame", tint: NellPalette.amberInk)
                metricTile("Protein", metric: protein, unit: "g", symbol: "circle.hexagongrid", tint: NellPalette.nutrition)
                metricTile("Carbs", metric: carbs, unit: "g", symbol: "leaf", tint: NellPalette.primary)
                metricTile("Fat", metric: fat, unit: "g", symbol: "drop", tint: NellPalette.warning)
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
        NellSectionHeader(title: "Today's Meals")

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
        let earlier = meals.filter { !Calendar.current.isDateInToday($0.timestamp) }
        NellSectionHeader(title: "Recent History")

        if earlier.isEmpty {
            Text("Meals from previous days will appear here.")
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
        meals.filter { Calendar.current.isDateInToday($0.timestamp) }
    }
}

/// A single read-only route for both today's records and historical meals.
private struct NellMealRows: View {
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
                        Divider().padding(.leading, 50)
                    }
                }
            }
        }
    }

    private func mealRow(_ meal: Meal) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.sm) {
            Circle()
                .fill(NellPalette.nutrition)
                .frame(width: 10, height: 10)
                .padding(.top, 6)
                .accessibilityHidden(true)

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

            Text(NellNutritionMetric([meal.calories.map(Double.init)]).formatted(unit: "kcal"))
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
                .accessibilityLabel(
                    meal.calories.map { $0 >= 0 } == true
                        ? "\(meal.calories ?? 0) kilocalories recorded"
                        : "Calories not recorded"
                )
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NellPalette.textTertiary)
                .accessibilityHidden(true)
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
    }

    private func valueRow(_ title: String, value: Double?, unit: String) -> some View {
        let metric = NellNutritionMetric([value])
        return LabeledContent(title) {
            Text(metric.total == nil ? "Not recorded" : metric.formatted(unit: unit))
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
