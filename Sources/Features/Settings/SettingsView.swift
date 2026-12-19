import SwiftData
import SwiftUI

/// Configuration only. Product destinations such as plans, active sessions,
/// history and progress remain in the Train tab.
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var replayingSetup = false

    @AppStorage(NellAIConnection.consentKey) private var aiConsentData = Data()
    @State private var isHealthSyncing = false
    @State private var healthStatus = "Not connected yet."

    private let healthKit = HealthKitService()

    private var repo: HealthDataRepository {
        HealthDataRepository(context: modelContext)
    }

    var body: some View {
        Form {
            profileSection
            experienceSection
            NavigationLink {
                NellWorkoutActivitySettingsView()
            } label: {
                Label("Lock Screen & Live Activities", systemImage: "lock.rectangle")
            }
            coachConnectionSection
            appleHealthSection
            privacySection
        }
        .scrollContentBackground(.hidden)
        .background(Theme.GradientToken.grouped)
        .navigationTitle("Settings")
        .fullScreenCover(isPresented: $replayingSetup) {
            NellOnboardingView(mode: .replay)
        }
    }

    private var profileSection: some View {
        Section("Profile and goals") {
            NavigationLink {
                NellProfilePreferencesView()
            } label: {
                Label("Personalisation and profile", systemImage: "person.crop.circle")
            }
            .accessibilityIdentifier("settings.profile")

            NavigationLink {
                WorkoutLocationsView()
            } label: {
                Label("Equipment and locations", systemImage: "mappin.and.ellipse")
            }
        }
    }

    private var experienceSection: some View {
        Section("App experience") {
            NavigationLink {
                NellAppearanceSettingsView()
            } label: {
                Label("Appearance and accessibility", systemImage: "circle.lefthalf.filled")
            }

            Button {
                replayingSetup = true
            } label: {
                Label("Show first-run setup again", systemImage: "arrow.counterclockwise")
            }
        }
    }

    private var coachConnectionSection: some View {
        let _ = aiConsentData
        return Section {
            NavigationLink {
                NellAIConnectionView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("AI connection")
                        Text(NellAIConnection.active?.provider.name ?? "Offline")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                } icon: { Image(systemName: "key.horizontal") }
            }
            .accessibilityIdentifier("settings.ai.connection")
            NavigationLink {
                NellAIUsageView()
            } label: {
                Label("AI usage and budget", systemImage: "chart.bar.xaxis")
            }
            .accessibilityIdentifier("settings.ai.usage")
            NavigationLink {
                NellAISetupGuideView()
            } label: {
                Label("AI setup guide", systemImage: "book.closed")
            }
            .accessibilityIdentifier("settings.ai.guide")
        } header: {
            Text("Coach connection")
        } footer: {
            Text("AI is optional. No Nell subscription or payments. Manual health and workout logging remain available offline.")
        }
    }

    private var appleHealthSection: some View {
        Section {
            Label(
                healthKit.isAvailable ? "Available on this device." : "Not available on this device.",
                systemImage: healthKit.isAvailable ? "heart.text.square" : "exclamationmark.triangle"
            )
            .foregroundStyle(healthKit.isAvailable ? NellPalette.textSecondary : NellPalette.destructive)

            Button("Connect Apple Health", action: connectAppleHealth)
                .disabled(!healthKit.isAvailable || isHealthSyncing)

            Button("Sync Apple Health", action: syncAppleHealth)
                .disabled(!healthKit.isAvailable || isHealthSyncing)

            if isHealthSyncing {
                HStack(spacing: Theme.Spacing.xs) {
                    ProgressView()
                    Text("Syncing…")
                }
            }

            Text(healthStatus)
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        } header: {
            Text("Apple Health")
        } footer: {
            Text(
                "Nell reads Apple Health activity, workouts, sleep and heart summaries for personal coaching. "
                    + "Raw HealthKit samples stay on device. Compact summaries reach an AI provider only after separate permission to share saved context."
            )
        }
    }

    private var privacySection: some View {
        Section("Privacy, safety and product") {
            NavigationLink {
                NellPrivacySettingsView()
            } label: {
                Label("Privacy and safety", systemImage: "lock.shield")
            }
            .accessibilityIdentifier("settings.privacy")

            NavigationLink {
                NellAboutView()
            } label: {
                Label("About Nell", systemImage: "info.circle")
            }

            Text("Nell does not diagnose or replace professional care.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }

    private func connectAppleHealth() {
        isHealthSyncing = true
        healthStatus = "Requesting Apple Health permission…"
        Task { @MainActor in
            do {
                try await healthKit.requestAuthorization()
                healthStatus = "Connected. Tap Sync Apple Health to import recent data."
            } catch {
                healthStatus = Self.describeHealthError(error)
            }
            isHealthSyncing = false
        }
    }

    private func syncAppleHealth() {
        isHealthSyncing = true
        healthStatus = "Syncing recent Apple Health data…"
        let generation = NellLocalDataGeneration.current
        Task { @MainActor in
            defer { isHealthSyncing = false }
            do {
                try await healthKit.requestAuthorization()
                guard generation == NellLocalDataGeneration.current else { return }
                let imports = try await healthKit.fetchDailyImports(days: 30)
                // Never re-create erased records from a pre-reset import.
                guard generation == NellLocalDataGeneration.current else { return }
                repo.applyHealthImports(imports)
                _ = repo.refreshTodayRollup()
                healthStatus = imports.isEmpty
                    ? "Connected, but no recent Apple Health data was found."
                    : "Synced \(imports.count) day(s) from Apple Health."
            } catch {
                healthStatus = Self.describeHealthError(error)
            }
        }
    }

    private static func describeHealthError(_ error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription {
            return description
        }
        return "Could not sync Apple Health. Check permissions in the Health app."
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .modelContainer(PersistenceController.preview.container)
}
