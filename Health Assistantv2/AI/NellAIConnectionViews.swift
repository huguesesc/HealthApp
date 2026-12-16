import SwiftUI

struct NellAIConnectionView: View {
    @AppStorage(NellAIConnection.consentKey) private var grantData = Data()
    @State private var selected = NellAIConnection.consent()?.provider ?? .anthropic
    @State private var draftKey = ""
    @State private var allowMessages = false
    @State private var allowSavedContext = false
    @State private var paidGemini = false
    @State private var hasKey = false
    @State private var hasLegacyKey = false
    @State private var busy = false
    @State private var removing = false
    @State private var removingAll = false
    @State private var message: String?
    @State private var failure = false

    private var active: NellAIConsent? {
        _ = grantData
        return NellAIConnection.active
    }

    var body: some View {
        NellScreen {
            NellSectionHeader(title: "AI connection", subtitle: "Choose how Nell accesses an AI service.")
            NellFeaturedCard(tint: NellPalette.primary) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Label(active?.provider.name ?? "Offline mode",
                          systemImage: active == nil ? "iphone" : "checkmark.shield")
                        .font(Theme.FontToken.cardTitle)
                        .foregroundStyle(NellPalette.textPrimary)
                    Text(active == nil ? "No model requests are sent. Manual nutrition, training and health tracking remain available."
                         : "Usage is billed by the connected provider. There is no Nell subscription.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    if active != nil {
                        Button("Disconnect", action: disconnect)
                            .buttonStyle(.nellSecondary)
                            .accessibilityIdentifier("ai.disconnect")
                    }
                }
            }
            if NellAIProvider.directDeveloperAccess {
                developerConnection
            } else {
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Label("Secure connection not available yet", systemImage: "lock.shield")
                            .font(Theme.FontToken.cardTitle)
                        Text("Direct API keys are restricted to development builds. A reviewed backend or provider authorization is required before distributing connected AI.")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }

            if !NellAIProvider.directDeveloperAccess && (NellAIConnection.consent() != nil ||
                NellAIProvider.allCases.contains(where: { APIKeyStore.read(provider: $0) != nil }) ||
                APIKeyStore.hasLegacyClaudeKey) {
                Button("Delete all saved developer credentials", role: .destructive) { removingAll = true }
                    .font(Theme.FontToken.secondaryBody)
            }

            if let message {
                Label(message, systemImage: failure ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(failure ? NellPalette.destructive : NellPalette.primary)
                    .accessibilityIdentifier("ai.status")
            }

            NavigationLink {
                NellAISetupGuideView()
            } label: {
                Label("Read the setup guide", systemImage: "book.closed")
            }
            .buttonStyle(.nellSecondary)
            .accessibilityIdentifier("ai.guide")
            NavigationLink {
                NellAIUsageView()
            } label: {
                Label("Usage and spending limits", systemImage: "chart.bar.xaxis")
            }
            .buttonStyle(.nellSecondary)
            .accessibilityIdentifier("ai.usage")
        }
        .navigationTitle("AI connection")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear { loadSelection() }
        .onChange(of: selected) { loadSelection() }
        .confirmationDialog("Remove this saved API key?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove key", role: .destructive) {
                perform {
                    try APIKeyStore.clear(provider: selected)
                    if selected == .anthropic { try APIKeyStore.removeLegacyClaudeKey() }
                    loadSelection()
                    message = "Key removed from this device. Revoke it at the provider if it is no longer needed."
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This stops use of the credential in Nell. It does not revoke the provider's key or delete data already sent.")
        }
        .confirmationDialog("Delete all saved AI credentials?", isPresented: $removingAll, titleVisibility: .visible) {
            Button("Delete credentials", role: .destructive) {
                perform {
                    NellAIConnection.disconnect()
                    for provider in NellAIProvider.allCases { try APIKeyStore.clear(provider: provider) }
                    try APIKeyStore.removeLegacyClaudeKey()
                    loadSelection()
                    message = "Credentials removed from this device."
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This does not delete your health records or revoke the keys at their providers.")
        }
    }

    private var developerConnection: some View {
        VStack(alignment: .leading, spacing: NellLayout.sectionSpacing) {
            NellSectionHeader(title: "Developer connection", subtitle: "Experimental direct API access. Not approved for TestFlight or public distribution.")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Picker("Provider", selection: $selected) {
                        ForEach(NellAIProvider.allCases) { provider in Text(provider.name).tag(provider) }
                    }
                    .accessibilityIdentifier("ai.provider")
                    .disabled(busy)
                    Text("Quick tasks: \(selected.extractionModel)\nCoach: \(selected.coachModel)")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                    Divider()
                    SecureField(hasKey ? "Replace saved key" : "Your provider API key", text: $draftKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .accessibilityIdentifier("ai.key")
                    Button(hasKey ? "Replace key" : "Save key") {
                        perform {
                            try APIKeyStore.save(draftKey, provider: selected)
                            draftKey = ""
                            loadSelection()
                            message = "Key saved to this device. Select sharing permissions before enabling AI."
                        }
                    }
                    .buttonStyle(.nellSecondary)
                    .disabled(busy || draftKey.trimmed.isEmpty)
                    .accessibilityIdentifier("ai.key.save")
                    if hasKey {
                        Label("Credential stored on this device", systemImage: "key.horizontal")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                    if selected == .anthropic && hasLegacyKey && !hasKey {
                        Button("Import previously saved Claude key") {
                            perform {
                                try APIKeyStore.importLegacyClaudeKey()
                                loadSelection()
                                message = "Existing key migrated. Explicit permission is still required."
                            }
                        }
                        .buttonStyle(.nellSecondary)
                    }
                    if hasKey || (selected == .anthropic && hasLegacyKey) {
                        Button("Remove saved key", role: .destructive) { removing = true }
                            .font(Theme.FontToken.secondaryBody)
                            .disabled(busy)
                    }
                }
            }

            NellSectionHeader(title: "Sharing permissions", subtitle: "Draft changes take effect when you apply them or disconnect.")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Toggle("Allow messages and submitted descriptions", isOn: $allowMessages)
                        .accessibilityIdentifier("ai.consent.messages")
                    Text("Your chat messages, meal descriptions and workout text will be sent to \(selected.name) when you explicitly request AI. They may contain health or personal data. The provider may retain information under its own policy.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                    Divider()
                    Toggle("Allow saved health and training context", isOn: $allowSavedContext)
                        .disabled(!allowMessages)
                        .accessibilityIdentifier("ai.consent.context")
                    Text("Optional: saved summaries, meals, workout plans, equipment, injury and profile notes, body metrics, sleep and compact Apple Health summaries. Cycle entries and exact birthday are excluded from automatic context. Sex and age need separate profile permission.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                    if selected == .gemini {
                        Divider()
                        Toggle("I use a paid Gemini API project for adult developer testing", isOn: $paidGemini)
                        Text("Google restricts unpaid-service handling of personal data and requires paid services for API clients in the EEA, UK and Switzerland. Nell cannot verify the billing tier. Review terms; do not use Gemini for medical advice.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                    Link("Provider data policy", destination: selected.privacyURL)
                        .font(Theme.FontToken.secondaryBody.weight(.medium))
                    Button(active?.provider == selected ? "Apply permissions" : "Enable this connection") {
                        perform {
                            if !allowMessages {
                                disconnect()
                            } else {
                                try NellAIConnection.authorize(selected, savedContext: allowSavedContext, paidGeminiProject: paidGemini)
                                message = "Connection enabled. New chats use only this provider and the saved permissions."
                            }
                        }
                    }
                    .buttonStyle(.nellPrimary)
                    .disabled(busy || !hasKey ||
                        (!allowMessages && active?.provider != selected) ||
                        (allowMessages && selected == .gemini && !paidGemini))
                    .accessibilityIdentifier("ai.connect")
                    if active?.provider == selected {
                        Button(busy ? "Testing…" : "Verify models") { verify() }
                            .buttonStyle(.nellSecondary)
                            .disabled(busy)
                            .accessibilityIdentifier("ai.verify")
                        Text("Verification sends a tiny synthetic request to each configured model. It uses API credits but no health information.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }
            Text("Changing provider or permissions starts a fresh outbound conversation. Disconnecting stops future requests; a dispatched request may still be billed and retained by its provider.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }

    private func loadSelection() {
        hasKey = APIKeyStore.read(provider: selected) != nil
        hasLegacyKey = APIKeyStore.hasLegacyClaudeKey
        draftKey = ""
        let grant = NellAIConnection.consent()
        allowMessages = grant?.provider == selected
        allowSavedContext = grant?.provider == selected && grant?.savedContext == true
        paidGemini = grant?.provider == selected && grant?.paidGeminiProject == true
        message = nil
        failure = false
    }

    private func disconnect() {
        NellAIConnection.disconnect()
        loadSelection()
        message = "Disconnected. Saved records and usage history are unchanged."
    }

    private func perform(_ action: () throws -> Void) {
        failure = false
        message = nil
        do { try action() }
        catch {
            failure = true
            message = AIErrorMessage.describe(error, operation: "connection")
        }
    }

    private func verify() {
        guard !busy, let grant = active, grant.provider == selected else { return }
        busy = true
        message = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                try await NellAITransport(grant: grant).verify()
                guard NellAIConnection.active == grant else { throw AIClientError.connectionChanged }
                failure = false
                message = "Both configured model routes responded successfully."
            } catch {
                failure = true
                message = AIErrorMessage.describe(error, operation: "connection test")
            }
        }
    }
}

struct NellAISetupGuideView: View {
    var body: some View {
        NellScreen {
            NellSectionHeader(title: "Connect AI safely", subtitle: "Nell works without an AI account. Use this guide for development testing only.")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("Before connecting").font(Theme.FontToken.cardTitle)
                    Text("A ChatGPT, Claude or Gemini consumer subscription does not automatically include API access. Your own provider account pays for model requests, not Nell.")
                    Text("Never use a shared or administrator key. Use a dedicated test project, restrict permissions where available, and set limits in the provider console. Never paste keys into chat, screenshots or GitHub.")
                    Text("The device Keychain is safer than embedding a key in the app, but cannot make mobile API credentials impossible to extract. Connected AI is not enabled in distributed builds yet.")
                }
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
            }
            ForEach(NellAIProvider.allCases) { provider in
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Text(provider.name).font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text(instructions(provider))
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                        Link("Official developer instructions", destination: provider.documentationURL)
                        Link("Current pricing", destination: provider.pricingURL)
                        Link("Data handling and terms", destination: provider.privacyURL)
                    }
                    .font(Theme.FontToken.secondaryBody)
                }
            }
            NellSectionHeader(title: "Finish in Nell")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("1. Select the matching provider in AI connection.")
                    Text("2. Save your dedicated test key. Review and apply sharing permissions.")
                    Text("3. Set a local monthly budget and verify the configured models.")
                    Text("4. Monitor your provider's actual bill. Nell's usage estimates are local and may differ.")
                    Text("5. Disconnect any time. Revoke the key at the provider when finished.")
                }
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
            }
            NellSectionHeader(title: "Account linking")
            NellCard {
                Text("We are evaluating Anthropic Linked billing and Sign in with ChatGPT for eligible applications. Neither is connected yet. No purchases, subscriptions or Nell credit balances are enabled.")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
        .navigationTitle("AI setup guide")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func instructions(_ provider: NellAIProvider) -> String {
        switch provider {
        case .anthropic:
            return "Use the Claude Console to create a dedicated API workspace/key, configure API billing and a spend limit where available. Nell uses Haiku for quick tasks and Sonnet for Coach."
        case .openAI:
            return "Use the OpenAI API platform to create a dedicated test project and restricted API key. Configure and monitor API billing separately from ChatGPT. OpenAI recommends server-side keys; this direct adapter is developer testing only."
        case .gemini:
            return "Use Google AI Studio and an eligible paid API project. Review Google terms, regional restrictions and data use before sending anything. Free-tier requests must not contain personal or sensitive data. Adult developer testing only."
        }
    }
}

struct NellAIUsageView: View {
    @AppStorage(NellAIConnection.monthlyBudgetKey) private var budgetCents = NellAIConnection.defaultBudgetCents
    @State private var ledger: NellAIUsageLedger?
    @State private var failed = false

    private var entries: [NellAIUsageEntry] { ledger?.entriesThisMonth() ?? [] }
    private var reported: Int64 { entries.filter { $0.status == .reported }.reduce(0) { $0 + $1.microUSD } }
    private var reserved: Int64 { entries.filter { $0.status != .reported }.reduce(0) { $0 + $1.microUSD } }

    var body: some View {
        NellScreen {
            NellSectionHeader(title: "AI usage", subtitle: "Your local estimate of Nell's API requests this UTC calendar month.")
            if failed {
                NellEmptyState(title: "Usage unavailable", message: "Nell cannot safely read its usage ledger. Requests are blocked rather than resetting it.", systemImage: "exclamationmark.shield")
            } else if let ledger {
                NellFeaturedCard(tint: NellPalette.primary) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Text("Estimated provider cost").font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                        Text(dollars(reported)).font(Theme.FontToken.metric)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("\(dollars(reserved)) additionally reserved or unconfirmed")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                        let limit = Double(max(budgetCents, 0)) * 10_000
                        ProgressView(value: limit > 0 ? min(Double(ledger.used()) / limit, 1) : 0)
                            .tint(NellPalette.primary)
                        Text(budgetCents == 0 ? "New AI calls paused" : "\(dollars(ledger.used())) counted toward \((Double(budgetCents) / 100).formatted(.currency(code: "USD"))) local budget")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        Picker("Monthly local budget", selection: $budgetCents) {
                            Text("Pause all requests").tag(0)
                            ForEach([100, 200, 500, 1000, 2000, 5000, 10000], id: \.self) { cents in
                                Text((Double(cents) / 100).formatted(.currency(code: "USD"))).tag(cents)
                            }
                        }
                        .accessibilityIdentifier("ai.budget")
                        Text("This is an advisory per-device limit based on estimated token costs, not a provider-enforced account cap. Reinstalling or changing the device can lose local usage history. Set actual account limits at your provider.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
                NellSectionHeader(title: "By feature")
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        ForEach(NellAIOperation.allCases, id: \.rawValue) { operation in
                            let group = entries.filter { $0.operation == operation }
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(operation.title).font(Theme.FontToken.secondaryBody.weight(.semibold))
                                    Text("\(group.count) requests")
                                        .font(Theme.FontToken.caption)
                                        .foregroundStyle(NellPalette.textSecondary)
                                }
                                Spacer()
                                Text(dollars(group.reduce(0) { $0 + $1.microUSD }))
                                    .font(Theme.FontToken.secondaryBody)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                NellSectionHeader(title: "By provider")
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        ForEach(NellAIProvider.allCases) { provider in
                            HStack {
                                Text(provider.name).font(Theme.FontToken.secondaryBody)
                                Spacer()
                                Text(dollars(entries.filter { $0.provider == provider }.reduce(0) { $0 + $1.microUSD }))
                                    .font(Theme.FontToken.secondaryBody)
                            }
                        }
                    }
                }
                NellSectionHeader(title: "Recent requests")
                if entries.isEmpty {
                    NellEmptyState(title: "No metered requests", message: "Your usage will appear after a connection test or an AI request.", systemImage: "chart.bar")
                } else {
                    NellCard {
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            ForEach(Array(entries.reversed().prefix(12))) { entry in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(entry.operation.title).font(Theme.FontToken.secondaryBody.weight(.semibold))
                                        Spacer()
                                        Text(dollars(entry.microUSD)).font(Theme.FontToken.secondaryBody)
                                    }
                                    Text("\(entry.model) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(Theme.FontToken.caption)
                                        .foregroundStyle(NellPalette.textSecondary)
                                    if let input = entry.inputTokens, let output = entry.outputTokens {
                                        Text("\(input) input · \(output) output tokens")
                                            .font(Theme.FontToken.caption)
                                            .foregroundStyle(NellPalette.textSecondary)
                                    } else {
                                        Text("Unconfirmed — estimated reservation retained")
                                            .font(Theme.FontToken.caption)
                                            .foregroundStyle(NellPalette.textSecondary)
                                    }
                                }
                                Divider()
                            }
                        }
                    }
                }
                Text("Rates reviewed \(NellAIPrice.reviewed). USD before taxes, account discounts, exchange rates and provider adjustments. Failed or interrupted calls can incur provider charges. No prompts, keys or health records are kept in this ledger.")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("AI usage and budget")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(action: reload) { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Refresh usage") } }
        .onAppear(perform: reload)
    }

    private func reload() {
        do { ledger = try NellAIUsageStore.shared.snapshot(); failed = false }
        catch { ledger = nil; failed = true }
    }

    private func dollars(_ microUSD: Int64) -> String {
        (Double(microUSD) / 1_000_000).formatted(.currency(code: "USD").precision(.fractionLength(2...4)))
    }
}
