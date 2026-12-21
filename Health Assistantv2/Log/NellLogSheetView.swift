import SwiftUI
import SwiftData

struct NellLogSheetView: View {
    @Query(sort: \HealthProfile.createdAt, order: .forward) private var profiles: [HealthProfile]

    @State private var selectedCategory: NellLogCategory?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var mealText = ""
    @State private var workoutText = ""

    private var naturalText: Binding<String> {
        selectedCategory == .meal ? $mealText : $workoutText
    }
    @State private var path: [NellLogDestination] = []

    private var hasDescriptions: Bool { !mealText.isEmpty || !workoutText.isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
                    NellCompanionStage(pose: .steady, size: 96) { header }
                    categoryGrid

                    if selectedCategory?.supportsNaturalLanguage == true {
                        naturalLanguageCard
                    } else if let selectedCategory {
                        directEntryCard(for: selectedCategory)
                    }
                }
                .padding(NellLayout.screenPadding)
            }
            .background(NellAtmosphere())
            .tint(NellPalette.primary)
            .protectDraft(hasDescriptions, closeTitle: "Done")
            .navigationDestination(for: NellLogDestination.self) { destination in
                destination.screen {
                    switch destination {
                    case .meal: mealText = ""
                    case .workout: workoutText = ""
                    default: break
                    }
                }
            }
        }
        .interactiveDismissDisabled(hasDescriptions || !path.isEmpty)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("What would you like to log?")
                .font(Theme.FontToken.largeScreenTitle)
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(NellPalette.textPrimary)

            Text("Choose what to record, then review it before saving.")
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }

    private var categoryGrid: some View {
        LazyVGrid(
            columns: dynamicTypeSize >= .xxLarge
                ? [GridItem(.flexible())]
                : [GridItem(.flexible(), spacing: Theme.Spacing.sm), GridItem(.flexible())],
            spacing: Theme.Spacing.sm
        ) {
            ForEach(NellLogCategory.allCases.filter { $0 != .cycle || profiles.first?.isCycleTrackingEnabled == true }) { category in
                categoryButton(category)
            }
        }
    }

    private func categoryButton(_ category: NellLogCategory) -> some View {
        Button {
            selectedCategory = category
        } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    NellIconBadge(symbol: category.symbol, tint: category.tint, size: 44)
                    Spacer()
                    if selectedCategory == category {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(category.tint)
                            .accessibilityHidden(true)
                    }
                }

                Text(category.title)
                    .font(Theme.FontToken.cardTitle)
                    .foregroundStyle(NellPalette.textPrimary)

                Text(category.subtitle)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
            .nellGlassCard(tint: category.tint, interactive: true)
            .overlay {
                if selectedCategory == category {
                    RoundedRectangle(cornerRadius: NellLayout.cardRadius, style: .continuous)
                        .strokeBorder(category.tint, lineWidth: Theme.Border.focused)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(category.title), \(category.subtitle)")
        .accessibilityAddTraits(selectedCategory == category ? .isSelected : [])
    }

    private var naturalLanguageCard: some View {
        NellCard {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                NellTextField(
                    title: selectedCategory == .meal ? "Describe your meal" : "Describe your workout",
                    text: naturalText,
                    prompt: selectedCategory == .meal
                        ? "e.g. Greek yoghurt, berries and oats"
                        : "e.g. Push day — bench 3 × 8 at 60 kg",
                    axis: .vertical,
                    lineLimit: 2...5
                )

                Text("Continue to an editable entry. Nothing is saved until you review it.")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)

                Button {
                    continueWithNaturalText()
                } label: {
                    Label("Review entry", systemImage: "sparkles")
                }
                .buttonStyle(.nellPrimary)
                .disabled(naturalText.wrappedValue.trimmed.isEmpty)

                Button("Enter manually") {
                    continueWithNaturalText(allowEmpty: true)
                }
                .buttonStyle(.nellSecondary)
            }
        }
    }

    private func directEntryCard(for category: NellLogCategory) -> some View {
        NellFeaturedCard(tint: category.tint) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Label(category.directMessage, systemImage: category.symbol)
                    .font(Theme.FontToken.cardTitle)
                    .foregroundStyle(NellPalette.textPrimary)

                Text(category.directDetail)
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)

                Button("Continue") {
                    switch category {
                    case .sleep: path.append(.sleep)
                    case .checkIn: path.append(.checkIn)
                    case .cycle: path.append(.cycle)
                    case .meal, .workout: break
                    }
                }
                .buttonStyle(.nellPrimary)
            }
        }
    }

    private func continueWithNaturalText(allowEmpty: Bool = false) {
        guard let selectedCategory else { return }
        let text = naturalText.wrappedValue.trimmed
        guard allowEmpty || !text.isEmpty else { return }

        switch selectedCategory {
        case .meal:
            path.append(.meal(text))
        case .workout:
            path.append(.workout(text))
        case .sleep:
            path.append(.sleep)
        case .checkIn:
            path.append(.checkIn)
        case .cycle:
            path.append(.cycle)
        }
    }
}

enum NellLogDestination: Hashable, Sendable {
    case meal(String)
    case workout(String)
    case sleep
    case checkIn
    case cycle
    case progress

    @MainActor @ViewBuilder
    var screen: some View { screen(onSaved: {}) }

    @MainActor @ViewBuilder
    func screen(onSaved: @escaping () -> Void) -> some View {
        switch self {
        case .meal(let text): MealEntryView(initialText: text, onSaved: onSaved)
        case .workout(let text): WorkoutLogView(initialFreeformText: text, onSaved: onSaved)
        case .sleep: SleepEntryView()
        case .checkIn: CheckInView()
        case .cycle: NellCycleView()
        case .progress: NellProgressView()
        }
    }
}

// A form opened as manual stays manual even if connectivity returns mid-edit.
private struct NellManualEntryKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var nellManualEntryOnly: Bool {
        get { self[NellManualEntryKey.self] }
        set { self[NellManualEntryKey.self] = newValue }
    }
}

private enum NellLogCategory: String, CaseIterable, Identifiable {
    case meal
    case workout
    case sleep
    case checkIn
    case cycle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .meal: return "Meal"
        case .workout: return "Workout"
        case .sleep: return "Sleep"
        case .checkIn: return "Check-in"
        case .cycle: return "Cycle"
        }
    }

    var subtitle: String {
        switch self {
        case .meal: return "Food and nutrition"
        case .workout: return "Training and movement"
        case .sleep: return "Bedtime and recovery"
        case .checkIn: return "Energy, mood and stress"
        case .cycle: return "Period and symptoms"
        }
    }

    var symbol: String {
        switch self {
        case .meal: return "fork.knife"
        case .workout: return "figure.strengthtraining.traditional"
        case .sleep: return "moon.zzz"
        case .checkIn: return "face.smiling"
        case .cycle: return "calendar.badge.clock"
        }
    }

    var tint: Color {
        switch self {
        case .meal: return NellPalette.nutrition
        case .workout: return NellPalette.training
        case .sleep: return NellPalette.sleep
        case .checkIn: return NellPalette.primary
        case .cycle: return NellPalette.training
        }
    }

    var supportsNaturalLanguage: Bool {
        self == .meal || self == .workout
    }

    var directMessage: String {
        switch self {
        case .sleep: return "Log last night's sleep"
        case .checkIn: return "Record how you feel today"
        case .cycle: return "Record a cycle day"
        case .meal, .workout: return title
        }
    }

    var directDetail: String {
        switch self {
        case .sleep:
            return "Add bedtime, wake time, perceived quality and optional nap information."
        case .checkIn:
            return "Record energy, mood, soreness, focus and stress without making a medical claim."
        case .cycle:
            return "Log a date, bleeding and optional symptoms. Records stay local."
        case .meal, .workout:
            return ""
        }
    }
}

#Preview {
    NellLogSheetView()
        .modelContainer(PersistenceController.preview.container)
}
