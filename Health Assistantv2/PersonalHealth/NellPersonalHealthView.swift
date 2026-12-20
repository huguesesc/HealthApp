import SwiftData
import SwiftUI

/// The same draft fields are used in onboarding and settings. No sensitive
/// values are committed until the user explicitly saves or finishes.
struct NellPersonalHealthFields: View {
    @Binding var draft: NellPersonalHealthDraft
    var showCycleForEveryone = true
    @State private var importingBirthday = false
    @State private var birthdayMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("About you")
                    .font(Theme.FontToken.largeScreenTitle)
                    .foregroundStyle(NellPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Optional details for a more individual experience. Skip anything you prefer not to share.")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)
            }

            NellSectionHeader(title: "Personal health context")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Picker("Sex", selection: $draft.sex) {
                        ForEach(NellSexForHealth.allCases) { sex in
                            Text(sex.title).tag(sex)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(NellPalette.primary)
                    .accessibilityIdentifier("profile.sex")

                    Text("Sex is an optional health-context field, not a gender identity or an assessment of your abilities.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)

                    Divider()

                    if draft.birthdayText.trimmed.isEmpty {
                        NellTextField(title: "Birth year (optional)", text: $draft.birthYearText, prompt: "e.g. 1995")
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("profile.birthyear")
                    }
                    NellTextField(title: "Exact birthday (optional)", text: $draft.birthdayText, prompt: "YYYY-MM-DD")
                        .keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("profile.birthday")

                    Button(action: importBirthday) {
                        Label(importingBirthday ? "Reading Apple Health…" : "Import birthday from Apple Health", systemImage: "heart.text.square")
                    }
                    .buttonStyle(.nellSecondary)
                    .disabled(importingBirthday || !HealthKitService().isAvailable)
                    Text("The exact date stays in your local profile. Review it before saving; it is never sent to Coach.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                    if let birthdayMessage {
                        Text(birthdayMessage)
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                    if !draft.isValid {
                        Text("Use a valid year or YYYY-MM-DD date between 1900 and today, or leave blank.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.destructive)
                    }
                }
            }

            if showCycleForEveryone || draft.sex == .female || draft.cycleTracking {
                NellFeaturedCard(tint: NellPalette.training) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Label("Cycle tracking", systemImage: "calendar.badge.clock")
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("Keep a private record of periods and symptoms. Enable this only if it is relevant to you.")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                        Toggle("Show cycle tracking", isOn: $draft.cycleTracking)
                            .tint(NellPalette.primary)
                            .accessibilityIdentifier("profile.cycle.optin")
                        Text("You can turn tracking off without deleting past records.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }

            NellSectionHeader(title: "Sharing with Nell")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Toggle("Share sex and approximate age with Coach", isOn: $draft.shareWithCoach)
                        .tint(NellPalette.primary)
                        .accessibilityIdentifier("profile.demographics.share")
                    Text("If enabled, your connected AI service may receive these details when Nell reads your profile. Cycle records are not included. Previously shared conversation data may remain after you turn this off.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
        }
    }

    private func importBirthday() {
        guard !importingBirthday else { return }
        let original = (draft.birthYearText, draft.birthdayText)
        importingBirthday = true
        birthdayMessage = nil
        Task { @MainActor in
            defer { importingBirthday = false }
            do {
                let components = try await HealthKitService().fetchBirthDateComponents()
                guard draft.birthYearText == original.0, draft.birthdayText == original.1 else {
                    birthdayMessage = "Your draft changed. No date was overwritten."
                    return
                }
                if draft.applyImportedBirthday(components) {
                    birthdayMessage = "Birthday copied into the draft. Review and save to keep it."
                } else {
                    birthdayMessage = "No valid birthday was available. You can enter it manually."
                }
            } catch {
                birthdayMessage = "Birthday unavailable or permission not granted. Manual entry still works."
            }
        }
    }
}

struct NellPersonalHealthSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var draft = NellPersonalHealthDraft()
    @State private var original = NellPersonalHealthDraft()
    @State private var loaded = false
    @State private var error: String?
    @State private var saved = false
    @State private var generation = NellLocalDataGeneration.current

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }

    var body: some View {
        NellScreen {
            NellPersonalHealthFields(draft: $draft)
                .disabled(!loaded)
            Button("Save personal details", action: save)
                .buttonStyle(.nellPrimary)
                .disabled(!loaded || !draft.isValid || draft == original)

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(NellPalette.destructive)
                    .font(Theme.FontToken.secondaryBody)
            }
            if !loaded, error != nil {
                Button("Try again", action: load)
            }
            if saved {
                NellConfirmationCard(title: "Personal details saved", message: "Your choices are stored on this device.")
            }
            NavigationLink {
                NellCycleView()
            } label: {
                Label("Review cycle records", systemImage: "calendar.badge.clock")
            }
            .buttonStyle(.nellSecondary)
        }
        .navigationTitle("Personal health")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .protectDraft(loaded && draft != original, editor: true)
        .onAppear(perform: load)
        .onChange(of: draft) {
            guard loaded else { return }
            if draft != original { saved = false }
            error = nil
        }
    }

    private func load() {
        guard !loaded else { return }
        do {
            if let profile = try repo.existingProfileChecked() {
                draft = NellPersonalHealthDraft(profile: profile)
            }
            original = draft
            loaded = true
            error = nil
        } catch {
            self.error = "Could not read your personal details. Try again before editing."
        }
    }

    private func save() {
        do {
            guard generation == NellLocalDataGeneration.current else {
                throw NellDraftError("Local data changed. Reopen this form before saving.")
            }
            try repo.savePersonalHealth(draft, original: original)
            draft.birthYearText = draft.validatedBirthYear.map(String.init) ?? ""
            draft.birthdayText = draft.validatedBirthday ?? ""
            original = draft
            saved = true
            error = nil
        } catch let problem as NellDraftError {
            error = problem.message
            saved = false
        } catch {
            self.error = "Could not save your personal details. Your draft is still here."
            saved = false
        }
    }
}
