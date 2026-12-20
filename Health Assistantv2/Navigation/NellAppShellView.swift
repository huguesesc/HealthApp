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
                        Color.clear.frame(height: Theme.Size.tabBarHeight + Theme.Spacing.sm)
                    }
                }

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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            standardTab(.today)
            standardTab(.log)
            coachTab
            standardTab(.nutrition)
            standardTab(.train)
        }
        .frame(height: Theme.Size.tabBarHeight)
        .padding(.horizontal, Theme.Spacing.xs)
        .background(.ultraThinMaterial)
        .background(NellPalette.surface.opacity(colorScheme == .dark ? 0.97 : 0.95))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(NellPalette.border)
                .frame(height: Theme.Border.standard)
        }
        .ignoresSafeArea(edges: .bottom)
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
                    .frame(width: 44, height: 30)
                    .background {
                        if selection == section {
                            Capsule().fill(NellPalette.primary.opacity(0.13))
                        }
                    }
                    .accessibilityHidden(true)

                Text(section.rawValue)
                    .font(Theme.FontToken.tabLabel.weight(selection == section ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            .foregroundStyle(selection == section ? NellPalette.primary : NellPalette.textTertiary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: NellLayout.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.rawValue)
        .accessibilityAddTraits(selection == section ? .isSelected : [])
        .accessibilityIdentifier("shell.tab.\(section.rawValue.lowercased())")
    }

    private var coachTab: some View {
        Button {
            select(.coach)
        } label: {
            VStack(spacing: Theme.Spacing.xxs) {
                ZStack {
                    Circle()
                        .fill(NellPalette.surface)

                    Circle()
                        .stroke(
                            selection == .coach ? NellPalette.primary : NellPalette.border,
                            lineWidth: Theme.Border.coachKeyline
                        )

                    NellAssetImage(asset: .coachMark)
                        .clipShape(Circle())
                        .padding(4)
                }
                .frame(width: Theme.Size.coachTabDiameter, height: Theme.Size.coachTabDiameter)
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark
                        ? Theme.Opacity.darkShadow
                        : Theme.Opacity.lightShadow),
                    radius: 12,
                    y: 4
                )
                .offset(y: Theme.Size.coachTabVerticalOffset)

                Text(NellAppSection.coach.rawValue)
                    .font(Theme.FontToken.tabLabel.weight(selection == .coach ? .semibold : .medium))
                    .lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundStyle(selection == .coach ? NellPalette.primary : NellPalette.textTertiary)
                    .offset(y: Theme.Size.coachTabVerticalOffset)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Nell")
        .accessibilityAddTraits(selection == .coach ? .isSelected : [])
        .accessibilityHint("Open Nell for local actions or conversation")
        .accessibilityIdentifier("shell.tab.nell")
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
