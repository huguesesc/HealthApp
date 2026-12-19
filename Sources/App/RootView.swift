import SwiftData
import SwiftUI

/// App root using Nell's first-run experience and five-destination navigation.
struct RootView: View {
    @Environment(\.modelContext) private var modelContext

    @AppStorage("nell.onboarding.completed") private var onboardingComplete = false
    @AppStorage("nell.appearance") private var appearance = NellAppearancePreference.system.rawValue

    @State private var migrationFailed = false

    var body: some View {
        Group {
            if onboardingComplete {
                NellAppShellView()
                    .onAppear(perform: migrateOnboarding)
                    .alert("Could not import setup", isPresented: $migrationFailed) {
                        Button("Retry", action: migrateOnboarding)
                        Button("Later", role: .cancel) {}
                    } message: {
                        Text("Your saved profile is unchanged. Nell can try again on the next launch.")
                    }
            } else {
                NellOnboardingView(mode: .initial)
            }
        }
        .preferredColorScheme(preferredColorScheme)
        .modifier(NellWorkoutActivityBridge(onboardingComplete: onboardingComplete))
        .modifier(NellPrivacyGate())
    }

    private func migrateOnboarding() {
        do {
            try NellOnboardingProfileSynchronizer(context: modelContext).migrateIfNeeded()
        } catch {
            migrationFailed = true
        }
    }

    private var preferredColorScheme: ColorScheme? {
        NellAppearancePreference(rawValue: appearance)?.colorScheme
    }
}

#Preview {
    RootView()
        .modelContainer(PersistenceController.preview.container)
}
