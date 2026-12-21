import SwiftUI

struct NellAppShellView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var drafts = NellOpenDrafts()
    @State private var pendingTab: NellAppSection?
    @State private var selection: NellAppSection = .today
    @State private var presentedSheet: NellAppSheet?
    @State private var workoutLinkID: UUID?
    @State private var trainNavigationID = UUID()
    @State private var workoutFocused = false
    /// Owned here so the conversation persists across tab switches for the
    /// whole session instead of resetting each time the Coach tab rebuilds.
    @State private var coachEngine: ChatEngine?

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.GradientToken.screen
                .ignoresSafeArea()

            selectedContent
                .environment(\.nellWorkoutFocus, $workoutFocused)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !workoutFocused {
                        NellTabBar(selection: Binding(
                            get: { selection },
                            set: { tab in
                                if drafts.hasChanges { pendingTab = tab } else { selection = tab }
                            }
                        )) {
                            presentedSheet = .log
                        }
                    }
                }
        }
        .confirmationDialog("Discard unsaved changes and switch tabs?", isPresented: Binding(
            get: { pendingTab != nil }, set: { if !$0 { pendingTab = nil } }
        ), titleVisibility: .visible, presenting: pendingTab) { tab in
            Button("Discard changes", role: .destructive) { selection = tab }
            Button("Keep editing", role: .cancel) {}
        }
        .tint(NellPalette.primary)
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "nell", url.host == "workout" else { return }
            guard !drafts.hasChanges, presentedSheet == nil else { return }
            let sessions = HealthDataRepository(context: modelContext).resumableActiveWorkouts()
            if let requested = NellWorkoutLink.sessionID(from: url) {
                workoutLinkID = sessions.first(where: { $0.id == requested })?.id
            } else {
                workoutLinkID = sessions.first?.id
            }
            workoutFocused = false
            trainNavigationID = UUID()
            selection = .train
        }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .log:
                NellLogSheetView()
                    .tint(NellPalette.primary)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Theme.GradientToken.grouped)
            }
        }
        .environment(\.nellOpenDrafts, drafts)
    }

    @ViewBuilder
    private var selectedContent: some View {
        switch selection {
        case .today:
            NavigationStack { NellTodayView() }
        case .log:
            NavigationStack { NellTodayView() }
        case .coach:
            NavigationStack {
                NellCoachScreen(sharedEngine: $coachEngine)
            }
        case .nutrition:
            NavigationStack { NellNutritionView() }
        case .train:
            NavigationStack {
                NellTrainHomeView()
                    .navigationDestination(item: $workoutLinkID) { id in
                        if let session = HealthDataRepository(context: modelContext).resumableActiveWorkouts().first(where: { $0.id == id }) {
                            NellActiveWorkoutContainerView(session: session)
                        } else {
                            ContentUnavailableView("Workout no longer active", systemImage: "dumbbell")
                        }
                    }
            }
            .id(trainNavigationID)
        }
    }
}

private struct NellWorkoutFocusKey: EnvironmentKey {
    static let defaultValue: Binding<Bool> = .constant(false)
}

extension EnvironmentValues {
    var nellWorkoutFocus: Binding<Bool> {
        get { self[NellWorkoutFocusKey.self] }
        set { self[NellWorkoutFocusKey.self] = newValue }
    }
}

private enum NellAppSheet: String, Identifiable {
    case log
    var id: String { rawValue }
}

private enum NellAppSection: String, CaseIterable, Identifiable {
    case today = "Today"
    case log = "Log"
    case coach = "Nell"
    case nutrition = "Nutrition"
    case train = "Train"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .today: return "house"
        case .log: return "square.and.pencil"
        case .coach: return ""
        case .nutrition: return "fork.knife"
        case .train: return "figure.strengthtraining.traditional"
        }
    }

    var selectedSymbol: String {
        switch self {
        case .today: return "house.fill"
        case .log: return "square.and.pencil"
        case .coach: return ""
        case .nutrition: return "fork.knife"
        case .train: return "figure.strengthtraining.traditional"
        }
    }
}

private struct NellTabBar: View {
    @Binding var selection: NellAppSection
    let onLog: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            standardTab(.today)
            standardTab(.log)
            coachTab
            standardTab(.nutrition)
            standardTab(.train)
        }
        .padding(.vertical, Theme.Spacing.xs)
        .frame(minHeight: Theme.Size.tabBarHeight)
        .padding(.horizontal, Theme.Spacing.xs)
        .background {
            NellPalette.surface
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: Color.black.opacity(0.06), radius: 10, y: -3)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(NellPalette.border)
                .frame(height: Theme.Border.standard)
        }
    }

    private func standardTab(_ section: NellAppSection) -> some View {
        Button {
            if section == .log {
                onLog()
            } else {
                select(section)
            }
        } label: {
            VStack(spacing: Theme.Spacing.xxs) {
                Image(systemName: selection == section ? section.selectedSymbol : section.symbol)
                    .font(.system(size: Theme.Size.tabIcon, weight: selection == section ? .semibold : .medium))
                    .frame(width: 44, height: Theme.Size.coachTabDiameter)
                    .background {
                        if selection == section {
                            Capsule().fill(NellPalette.primary.opacity(0.13))
                        }
                    }
                    .accessibilityHidden(true)

                tabLabel(section)
            }
            .foregroundStyle(selection == section ? NellPalette.primary : NellPalette.textTertiary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: NellLayout.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.rawValue)
        .accessibilityShowsLargeContentViewer { Label(section.rawValue, systemImage: section.symbol) }
        .accessibilityAddTraits(selection == section ? .isSelected : [])
        .accessibilityIdentifier("shell.tab.\(section.rawValue.lowercased())")
    }

    private var coachTab: some View {
        Button {
            select(.coach)
        } label: {
            VStack(spacing: Theme.Spacing.xxs) {
                NellAssetImage(asset: .coachMark)
                    .clipShape(Circle())
                    .frame(width: Theme.Size.coachTabDiameter, height: Theme.Size.coachTabDiameter)
                    .background(selection == .coach ? NellPalette.primary.opacity(0.12) : Color.clear, in: Circle())
                    .overlay {
                        if selection == .coach {
                            Circle().strokeBorder(NellPalette.primary, lineWidth: Theme.Border.coachKeyline)
                        }
                    }

                tabLabel(.coach)
            }
            .foregroundStyle(selection == .coach ? NellPalette.primary : NellPalette.textTertiary)
            .frame(minHeight: NellLayout.minimumTouchTarget)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Nell")
        .accessibilityShowsLargeContentViewer { Text("Nell") }
        .accessibilityAddTraits(selection == .coach ? .isSelected : [])
        .accessibilityHint("Open Nell for local actions or conversation")
        .accessibilityIdentifier("shell.tab.nell")
    }

    private func tabLabel(_ section: NellAppSection) -> some View {
        Text(section.rawValue)
            .font(Theme.FontToken.tabLabel.weight(selection == section ? .bold : .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func select(_ section: NellAppSection) {
        guard section != selection else { return }
        if reduceMotion {
            selection = section
        } else {
            withAnimation(.easeInOut(duration: Theme.Motion.tabTransition)) {
                selection = section
            }
        }
    }
}

#Preview {
    NellAppShellView()
        .modelContainer(PersistenceController.preview.container)
}
