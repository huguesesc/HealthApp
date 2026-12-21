import SwiftData
import SwiftUI

/// Configuration only. Product destinations such as plans, active sessions,
/// history and progress remain in the Train tab.
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var replayingSetup = false

    @AppStorage(NellAIConnection.consentKey) private var aiConsentData = Data()
    @State private var confirmRemoval = false
    private var health: HealthSync { .shared }

    private var repo: HealthDataRepository {
        HealthDataRepository(context: modelContext, calendar: .current)
    }

    var body: some View {
        Form {
            NellCompanionStage(pose: .guardian, size: 76) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(NellBrand.productName)
                        .font(Theme.FontToken.largeScreenTitle)
                        .foregroundStyle(NellPalette.primary)
                    Text(NellBrand.descriptor)
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            profileSection.listRowBackground(NellPalette.surface)
            experienceSection.listRowBackground(NellPalette.surface)
            coachConnectionSection.listRowBackground(NellPalette.surface)
            appleHealthSection.listRowBackground(NellPalette.surface)
            privacySection.listRowBackground(NellPalette.surface)
        }
        .listSectionSpacing(Theme.Spacing.md)
        .environment(\.defaultMinListRowHeight, 54)
        .scrollContentBackground(.hidden)
        .background(NellAtmosphere())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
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
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
            }
            .accessibilityIdentifier("settings.profile")

            NavigationLink {
                WorkoutLocationsView()
            } label: {
                Label("Equipment and locations", systemImage: "mappin.and.ellipse")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.training))
            }
        }
    }

    private var experienceSection: some View {
        Section("App experience") {
            NavigationLink {
                NellAppearanceSettingsView()
            } label: {
                Label("Appearance and accessibility", systemImage: "circle.lefthalf.filled")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.sleep))
            }

            Button {
                replayingSetup = true
            } label: {
                Label("Show first-run setup again", systemImage: "arrow.counterclockwise")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
            }

            NavigationLink {
                NellWorkoutActivitySettingsView()
            } label: {
                Label("Lock Screen & Live Activities", systemImage: "lock.rectangle")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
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
                        if let grant = NellAIConnection.active {
                            Text("Developer access · \(grant.provider.name)")
                                .font(Theme.FontToken.caption)
                            NellAISharingStatus(grant: grant)
                        } else {
                            Text("Offline")
                                .font(Theme.FontToken.caption)
                                .foregroundStyle(NellPalette.textSecondary)
                        }
                    }
                } icon: { Image(systemName: "key.horizontal") }
                .labelStyle(NellSettingsLabelStyle(tint: NellPalette.sleep))
            }
            .accessibilityIdentifier("settings.ai.connection")
            NavigationLink {
                NellAIUsageView()
            } label: {
                Label("AI usage and budget", systemImage: "chart.bar.xaxis")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.amberInk))
            }
            .accessibilityIdentifier("settings.ai.usage")
            NavigationLink {
                NellAISetupGuideView()
            } label: {
                Label("AI setup guide", systemImage: "book.closed")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.sleep))
            }
            .accessibilityIdentifier("settings.ai.guide")
        } header: {
            Text("Coach connection")
        } footer: {
            Text("AI is optional. Providers may bill for requests. Manual logging works offline. Review which saved records can be sent in AI connection.")
                .foregroundStyle(NellPalette.textSecondary)
        }
    }

    private var appleHealthSection: some View {
        Section {
            HStack {
                if health.busy { ProgressView() }
                Text(health.message)
                    .accessibilityIdentifier("settings.health.status")
            }

            Button("Request Apple Health permissions") {
                health.start()
            }
            .disabled(!health.isAvailable || health.busy)

            Button("Sync Apple Health") {
                health.start(repository: repo)
            }
            .disabled(!health.isAvailable || health.busy)

            if case .finished(let receipt) = health.state {
                DisclosureGroup("Results for the last \(receipt.dayCount) days") {
                    ForEach(HealthMetric.allCases, id: \.self) { metric in
                        LabeledContent(metric.rawValue, value: outcomeText(receipt.outcomes[metric]))
                    }
                    Text("No records can mean there is no data or read access is limited.")
                        .font(.caption)
                }
            }

            Button("Remove local Apple Health imports", role: .destructive) {
                confirmRemoval = true
            }
            .disabled(health.busy)
            .confirmationDialog("Remove Apple Health imports from Nell?", isPresented: $confirmRemoval,
                                titleVisibility: .visible) {
                Button("Remove local imports", role: .destructive) {
                    health.removeImports(repository: repo)
                }
            } message: {
                Text("This removes synced summaries and measurements from Nell. "
                    + "Manual logs, your profile, Apple Health originals and permissions stay unchanged.")
            }
        } header: {
            Text("Apple Health")
        } footer: {
            Text(
                "Nell reads optional activity, workouts, sleep, heart rate, weight and height. "
                    + "Missing results keep earlier copies, which may be out of date. "
                    + "Raw samples stay on device. Compact summaries reach an AI provider only with separate saved-context permission."
            )
        }
    }

    private func outcomeText(_ outcome: HealthReadOutcome?) -> String {
        switch outcome {
        case .records: return "Records available"
        case .empty: return "No records"
        case .unreadable: return "Couldn’t read"
        case .unavailable: return "Unavailable"
        case .failed: return "Query failed"
        case nil: return "Unknown"
        }
    }

    private var privacySection: some View {
        Section("Privacy, safety and product") {
            NavigationLink {
                NellPrivacySettingsView()
            } label: {
                Label("Privacy and safety", systemImage: "lock.shield")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
            }
            .accessibilityIdentifier("settings.privacy")

            NavigationLink {
                NellAboutView()
            } label: {
                Label("About Nell", systemImage: "info.circle")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
            }

            Text("Nell does not diagnose or replace professional care.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .modelContainer(PersistenceController.preview.container)
}
