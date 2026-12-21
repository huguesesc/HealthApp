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
            NellAtmosphere()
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
        NellGlassGroup {
            HStack(alignment: .bottom, spacing: 8) {
                HStack(spacing: 0) {
                    standardTab(.today)
                    standardTab(.log)
                }
                .padding(5)
                .nellGlassPill()

                coachTab

                HStack(spacing: 0) {
                    standardTab(.nutrition)
                    standardTab(.train)
                }
                .padding(5)
                .nellGlassPill()
            }
        }
        .frame(maxWidth: 540)
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 5)
        .sensoryFeedback(.selection, trigger: selection)
        .background {
            LinearGradient(colors: [.clear, NellPalette.background.opacity(0.94)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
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
                    .frame(width: 38, height: 27)
                    .foregroundStyle(section == .log ? NellPalette.onPrimary :
                        (selection == section ? NellPalette.primary : NellPalette.textSecondary))
                    .background {
                        if section == .log {
                            Capsule().fill(Theme.GradientToken.primary())
                                .overlay { Capsule().strokeBorder(.white.opacity(0.42), lineWidth: 1) }
                                .shadow(color: NellPalette.primary.opacity(0.32), radius: 4, y: 2)
                        }
                    }
                    .accessibilityHidden(true)

                tabLabel(section)
            }
            .foregroundStyle(selection == section ? NellPalette.primary : NellPalette.textTertiary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 52)
            .background {
                if selection == section {
                    Capsule().fill(NellPalette.primary.opacity(0.13))
                        .overlay { Capsule().strokeBorder(NellPalette.primary.opacity(0.27), lineWidth: 1) }
                        .shadow(color: NellPalette.primary.opacity(0.22), radius: 5)
                }
            }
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
            VStack(spacing: 0) {
                NellMascotView(pose: selection == .coach ? .welcoming : .steady)
                    .frame(width: 46, height: 46)
                    .accessibilityHidden(true)
                tabLabel(.coach)
            }
            .foregroundStyle(selection == .coach ? NellPalette.primary : NellPalette.textSecondary)
            .frame(width: 70, height: 70)
            .background(NellPalette.primary.opacity(selection == .coach ? 0.15 : 0.05), in: Circle())
            .nellGlassPill(interactive: true)
            .overlay {
                Circle().strokeBorder(NellPalette.primary.opacity(selection == .coach ? 1 : 0.2),
                                      lineWidth: selection == .coach ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .background {
                Circle().fill(NellPalette.primary.opacity(0.25))
                    .shadow(color: NellPalette.primary.opacity(0.38), radius: 12, y: 4)
            }
            .contentShape(Circle())
            .padding(.bottom, 4)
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
