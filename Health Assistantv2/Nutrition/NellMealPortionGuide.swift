import SwiftUI

/// Optional inline instructions, not a barrier to quick manual logging.
struct NellMealPortionGuide: View {
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                tip("scalemass", "Weight", "Use grams or millilitres if you know them; say raw or cooked.")
                tip("fork.knife", "Serving size", "For food you did not weigh, describe the number and size: 2 large eggs, 1 small bowl, 1 slice.")
                tip("drop", "Extras", "Mention cooking oil, dressings, sauces, drinks and how much of the dish you ate.")
                Text("Example: 150 g cooked chicken, 200 g cooked rice, 1 tsp olive oil, half an avocado.")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Approximate portions are fine. Review estimates before saving.")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
            .padding(.top, Theme.Spacing.sm)
        } label: {
            Label("How to describe portions", systemImage: "info.circle")
                .font(Theme.FontToken.secondaryBody.weight(.semibold))
                .foregroundStyle(NellPalette.primary)
        }
        .tint(NellPalette.primary)
        .accessibilityIdentifier("meal.portion.guide")
    }

    private func tip(_ symbol: String, _ title: String, _ message: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.xs) {
            Image(systemName: symbol)
                .foregroundStyle(NellPalette.nutrition)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title).font(Theme.FontToken.secondaryBody.weight(.semibold))
                Text(message)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
