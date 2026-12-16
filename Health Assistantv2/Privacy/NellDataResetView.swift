import LocalAuthentication
import SwiftData
import SwiftUI
import UIKit

struct NellDataResetView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var count: Int?
    @State private var unfinished = false
    @State private var confirmation = ""
    @State private var authentication: LAContext?
    @State private var error: String?
    @State private var confirmErase = false

    private var ready: Bool {
        count != nil && !unfinished && confirmation == "ERASE" && authentication == nil
    }

    var body: some View {
        NellScreen {
            NellSectionHeader(title: "Erase local health records", subtitle: "This action cannot be undone inside Nell.")
            NellFeaturedCard(tint: NellPalette.primary) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Label("Before you reset", systemImage: "exclamationmark.shield")
                        .font(Theme.FontToken.cardTitle)
                        .foregroundStyle(NellPalette.destructive)
                    if let count {
                        Text("\(count) saved records")
                            .font(Theme.FontToken.metric)
                            .foregroundStyle(NellPalette.textPrimary)
                            .accessibilityIdentifier("privacy.reset.count")
                    }
                    Text("Deletes saved meals, workouts and sets, plans, sleep and wellbeing logs, imported summaries, body measurements, personal profile and cycle records from Nell. You will return to first-run setup.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    if unfinished {
                        Label("Finish or end your current workout before resetting.", systemImage: "dumbbell")
                            .font(Theme.FontToken.secondaryBody.weight(.semibold))
                            .foregroundStyle(NellPalette.destructive)
                            .accessibilityIdentifier("privacy.reset.blocked")
                    }
                }
            }

            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("What stays").font(Theme.FontToken.cardTitle)
                    Text("Your original Apple Health records and permissions, external export files, provider-side data and billing history, any device backups, stored API keys, App Lock and appearance settings. AI will be disconnected. Manage API keys in AI connection settings.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    Text("This is logical database deletion, not guaranteed forensic erasure of old storage pages or backups. Apple Health data can be imported again only if you request a sync.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Text("Confirm reset").font(Theme.FontToken.cardTitle)
                    Text("Type ERASE, review the final confirmation, and authenticate with Face ID, Touch ID or your device passcode.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    TextField("ERASE", text: $confirmation)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("privacy.reset.confirmation")
                        .disabled(unfinished || count == nil || authentication != nil)
                    Button(role: .destructive) {
                        confirmErase = true
                    } label: {
                        Label("Erase local records", systemImage: "trash")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.nellSecondary)
                    .disabled(!ready)
                    .accessibilityIdentifier("privacy.reset.erase")
                    if let error {
                        Text(error).font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.destructive)
                            .accessibilityIdentifier("privacy.reset.error")
                    }
                }
            }
        }
        .navigationTitle("Local reset")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: reload) { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh reset review")
                    .disabled(authentication != nil)
            }
        }
        .onAppear(perform: reload)
        .onChange(of: phase) { _, value in
            if value == .background {
                authentication?.invalidate()
                authentication = nil
                confirmation = ""
                confirmErase = false
            }
        }
        .onDisappear {
            authentication?.invalidate()
            authentication = nil
        }
        .confirmationDialog("Permanently erase Nell's saved records?", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Authenticate and erase", role: .destructive) { authenticate() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Export first if you want to keep a readable copy. Nell will not be able to restore it.")
        }
    }

    private func reload() {
        confirmation = ""
        error = nil
        do {
            count = try NellDataReset.recordCount(context: context)
            unfinished = try NellDataReset.hasUnfinishedWorkout(context: context)
        } catch {
            count = nil
            self.error = "Could not safely review the local records. Nothing was erased."
        }
    }

    private func authenticate() {
        guard ready, let expectedCount = count else { return }
        guard UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).count <= 1 else {
            error = "Close Nell's other windows before resetting."
            return
        }
        let auth = LAContext()
        var reason: NSError?
        guard auth.canEvaluatePolicy(.deviceOwnerAuthentication, error: &reason) else {
            error = "Device authentication is required. Set up a passcode in iPhone Settings first."
            return
        }
        authentication = auth
        error = nil
        Task { @MainActor in
            let success = (try? await auth.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: "Authorize deletion of your local Nell records")) == true
            guard authentication === auth else { return }
            authentication = nil
            guard success, phase != .background, confirmation == "ERASE" else {
                error = "Reset cancelled. Nothing was erased."
                return
            }
            guard UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).count <= 1 else {
                error = "Close Nell's other windows before resetting."
                return
            }
            do {
                try NellDataReset.eraseRecords(context: context, expectedCount: expectedCount)
                NellDataReset.finish()
            } catch {
                reload()
                self.error = "Reset did not complete. Check for an unfinished workout or changed records, then review and retry."
            }
        }
    }
}
