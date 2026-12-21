import SwiftData
import SwiftUI

/// Local to form labels so pushed screens retain their own label styles.
struct NellSettingsLabelStyle: LabelStyle {
    var tint: Color = NellPalette.primary

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            configuration.icon
                .font(.body.weight(.medium))
                .foregroundStyle(tint)
                .frame(minWidth: 32, minHeight: 32)
                .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            configuration.title
                .foregroundStyle(NellPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Theme.Spacing.xxs)
    }
}

enum NellAppearancePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Lightweight personalisation plus links into the authoritative SwiftData
/// profile. Goals, training context and movement considerations are no longer
/// edited through a second AppStorage-backed profile path.
struct NellProfilePreferencesView: View {
    @AppStorage("nell.profile.displayName") private var displayName = ""
    @State private var nameEdit = NellEdit("")
    @Query(sort: \HealthProfile.createdAt, order: .forward) private var profiles: [HealthProfile]

    var body: some View {
        Form {
            Section {
                TextField("Preferred name", text: $nameEdit.draft)
                    .textInputAutocapitalization(.words)
            } header: {
                Text("Personalisation")
            } footer: {
                Text("The preferred name is a display preference. Coach-relevant health and training information is stored in the local SwiftData profile.")
            }

            Section {
                NavigationLink {
                    NellPersonalHealthSettingsView()
                } label: {
                    Label("About you", systemImage: "person.text.rectangle")
                        .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
                }
                .accessibilityIdentifier("settings.personalHealth")
                NavigationLink {
                    NellCycleView()
                } label: {
                    Label("Cycle tracking and records", systemImage: "calendar.badge.clock")
                        .labelStyle(NellSettingsLabelStyle(tint: NellPalette.sleep))
                }
            } header: {
                Text("Personal health")
            } footer: {
                Text("Sex and birth year are optional. Cycle tracking is opt-in and can be managed here at any time.")
            }

            Section {
                NavigationLink {
                    ProfileView()
                } label: {
                    Label("Edit coaching profile", systemImage: "list.clipboard")
                        .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
                }

                NavigationLink {
                    HealthConsiderationsView()
                } label: {
                    Label("Movement considerations", systemImage: "figure.mind.and.body")
                        .labelStyle(NellSettingsLabelStyle(tint: NellPalette.training))
                }

                if let profile = profiles.first {
                    LabeledContent("Primary goal", value: profile.primaryGoal.displayName)
                    LabeledContent("Experience", value: profile.experienceLevel.displayName)

                    if let detail = profile.goalDetail, !detail.trimmed.isEmpty {
                        Text(detail)
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                } else {
                    Text("The profile will be created when onboarding finishes or when you save the coaching profile.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            } header: {
                Text("Health and training profile")
            } footer: {
                Text("Onboarding writes its confirmed choices into this same profile. Nell Coach reads this profile rather than a separate preference copy.")
            }
        }
        .listSectionSpacing(Theme.Spacing.section)
        .environment(\.defaultMinListRowHeight, 54)
        .scrollContentBackground(.hidden)
        .background(Theme.GradientToken.grouped)
        .navigationTitle("Personalisation")
        .onAppear {
            if !nameEdit.isDirty { nameEdit = NellEdit(displayName) }
        }
        .editorActions(nameEdit) {
            guard displayName == nameEdit.original else {
                throw NellDraftError("Your preferred name changed. Reopen this screen to review it.")
            }
            displayName = nameEdit.draft.trimmed
        }
    }
}

struct NellAppearanceSettingsView: View {
    @AppStorage("nell.appearance") private var appearance = NellAppearancePreference.system.rawValue

    var body: some View {
        Form {
            Section {
                ForEach(NellAppearancePreference.allCases) { preference in
                    Button {
                        appearance = preference.rawValue
                    } label: {
                        HStack {
                            Label(preference.title, systemImage: preference.symbol)
                                .labelStyle(NellSettingsLabelStyle())
                                .foregroundStyle(NellPalette.textPrimary)
                            Spacer()
                            if appearance == preference.rawValue {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(NellPalette.primary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(appearance == preference.rawValue ? NellPalette.elevatedSurface : NellPalette.surface)
                    .accessibilityAddTraits(appearance == preference.rawValue ? .isSelected : [])
                }
            } header: {
                Text("Appearance")
            } footer: {
                Text("System follows the appearance selected for this iPhone.")
            }

            Section("Accessibility") {
                Label("Dynamic Type is supported throughout the Nell component system.", systemImage: "textformat.size")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
                Label("Reduce Motion disables decorative motion where implemented.", systemImage: "figure.walk.motion")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
            }
        }
        .listSectionSpacing(Theme.Spacing.section)
        .environment(\.defaultMinListRowHeight, 54)
        .scrollContentBackground(.hidden)
        .background(Theme.GradientToken.grouped)
        .navigationTitle("Appearance")
    }
}

struct NellPrivacySettingsView: View {
    var body: some View {
        Form {
            NellCompanionStage(pose: .guardian, size: 88) {
                NellSectionHeader(title: "Local data", subtitle: "Health, nutrition and training records are stored locally by default.")
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            Section {
                Label("Connected service keys are stored in the device Keychain.", systemImage: "key.horizontal")
                    .labelStyle(NellSettingsLabelStyle(tint: NellPalette.sleep))
                NavigationLink {
                    NellDevicePrivacyView()
                } label: {
                    Label("App lock and screen privacy", systemImage: "lock.rectangle")
                        .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
                }
                .accessibilityIdentifier("privacy.device")
                NavigationLink {
                    NellDataControlView()
                } label: {
                    Label("Your data and export", systemImage: "square.and.arrow.up")
                        .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
                }
                .accessibilityIdentifier("privacy.data")
                NavigationLink {
                    NellDataResetView()
                } label: {
                    Label("Erase local health records", systemImage: "trash")
                        .labelStyle(NellSettingsLabelStyle(tint: NellPalette.destructive))
                }
                .accessibilityIdentifier("privacy.reset")
            }

            Section("Connected AI") {
                Text("Offline mode never sends model requests. You choose a provider and allow messages first. Health summaries, profile and health notes, training locations and saved plans each have a separate switch.")
                Text("Direct provider keys are a development-only experiment. Provider policies govern retention of transmitted data; disconnecting cannot recall information already sent.")
                NavigationLink("Manage AI permissions") { NellAIConnectionView() }
                NavigationLink("View local usage estimates") { NellAIUsageView() }
            }

            Section("Sensitive personal information") {
                Text("Sex and approximate age require both profile access for the provider and separate permission in Personal health. The exact birthday is excluded from automatic snapshots. Changing sharing starts a fresh provider conversation.")
                Text("Cycle records remain in Nell's local database and are not automatically sent to the Coach. Turning off tracking hides its daily shortcuts; you can review or delete past records in Personalisation.")
            }

            Section("Apple Health") {
                Text("Apple Health access is optional. Nell requests permission through iOS. The daily overview is local; sending compact summaries to Nell’s AI provider requires the Health summaries permission.")
                Text("Permissions can be changed at any time in the Health app or iPhone Settings.")
            }

            Section("Health and safety") {
                Text("Nell does not diagnose, prescribe treatment, or replace a physician, physiotherapist, dietitian, or other qualified professional.")
                Text("Do not rely on Nell for emergencies or urgent health decisions.")
            }
        }
        .listSectionSpacing(Theme.Spacing.section)
        .environment(\.defaultMinListRowHeight, 54)
        .scrollContentBackground(.hidden)
        .background(NellAtmosphere())
        .navigationTitle("Privacy and Safety")
    }
}

struct NellAboutView: View {
    var body: some View {
        NellScreen {
            NellBrandLockup(showsDescriptor: true)

            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(NellBrand.appStoreTitle)
                        .font(Theme.FontToken.cardTitle)
                        .foregroundStyle(NellPalette.textPrimary)

                    Text("Nell combines optional health summaries with user-confirmed logs, training plans and conversational guidance.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }

            NellCoachSuggestionCard(
                title: "Product principle",
                message: "Show recorded facts clearly, label uncertainty, and require confirmation before writing structured health information."
            )

            #if DEBUG
            NellCard {
                NavigationLink {
                    ExerciseCatalogDebugGalleryView()
                } label: {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Label("Exercise catalogue debug gallery", systemImage: "ladybug")
                            .labelStyle(NellSettingsLabelStyle(tint: NellPalette.primary))
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.primary)
                        Text("DEBUG-only inspector for stable IDs, aliases, media and fallback states.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the developer-only exercise catalogue inspector")
            }
            #endif
        }
        .navigationTitle("About Nell")
        .navigationBarTitleDisplayMode(.inline)
    }
}
