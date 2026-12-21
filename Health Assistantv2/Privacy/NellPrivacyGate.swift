import LocalAuthentication
import SwiftUI
import UIKit

enum NellPrivacyPreferences {
    static let lockKey = "nell.privacy.appLock"
}

/// Small state machine: a callback from a prior authentication attempt cannot
/// unlock the current session after backgrounding or a preference change.
struct NellUnlockState: Equatable {
    private(set) var unlocked = false
    private(set) var attempt: UUID?

    mutating func begin() -> UUID {
        let id = UUID()
        attempt = id
        return id
    }

    @discardableResult
    mutating func finish(_ id: UUID, success: Bool) -> Bool {
        guard attempt == id else { return false }
        attempt = nil
        unlocked = success
        return true
    }

    mutating func lock() {
        attempt = nil
        unlocked = false
    }
}

struct NellPrivacyGate: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(NellPrivacyPreferences.lockKey) private var lockEnabled = false
    @State private var state = NellUnlockState()
    @State private var authentication: LAContext?
    @State private var error: String?

    private var locked: Bool { lockEnabled && !state.unlocked }
    private var concealed: Bool { phase != .active || locked }

    func body(content: Content) -> some View {
        ZStack {
            // Keep navigation and active workout state alive beneath the gate.
            // Conceal the normal view and remove it from interaction/accessibility.
            // A scene-level cover also handles app-owned modal presentations.
            content
                .opacity(concealed ? 0 : 1)
                .allowsHitTesting(!concealed)
                .accessibilityHidden(concealed)
                .privacySensitive()
            if concealed {
                Theme.GradientToken.screen.ignoresSafeArea()
                if phase == .active && locked {
                    lockScreen
                } else {
                    VStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 36, weight: .light))
                        Text("Nell").font(Theme.FontToken.largeScreenTitle)
                        Text("Private health information")
                            .font(Theme.FontToken.secondaryBody)
                    }
                    .foregroundStyle(NellPalette.primary)
                    .accessibilityHidden(true)
                }
            }
        }
        // Avoid animating a transition with an exposed underlying frame.
        .animation(nil, value: concealed)
        // The root cover alone cannot cover SwiftUI sheets presented above it.
        // Add an opaque scene-level cover above all app presentations.
        .background {
            NellPrivacyWindowCover(visible: concealed,
                content: AnyView(windowCoverContent.environment(\.colorScheme, colorScheme)))
                .frame(width: 0, height: 0)
        }
        .onChange(of: phase) { _, value in
            if value == .background {
                resetLock()
                NellAIRequestCoordinator.shared.setBackgrounded(true)
            } else if value == .active {
                NellAIRequestCoordinator.shared.setBackgrounded(false)
            }
        }
        .onChange(of: lockEnabled) { resetLock() }
    }

    @ViewBuilder
    private var windowCoverContent: some View {
        ZStack {
            Theme.GradientToken.screen.ignoresSafeArea()
            if phase == .active && locked {
                lockScreen
            } else {
                VStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "lock.shield").font(.system(size: 36, weight: .light))
                    Text("Nell").font(Theme.FontToken.largeScreenTitle)
                }
                .foregroundStyle(NellPalette.primary)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var lockScreen: some View {
        VStack(spacing: Theme.Spacing.section) {
            Image(systemName: "lock.shield")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(NellPalette.primary)
                .accessibilityHidden(true)
            Text("Nell is locked")
                .font(Theme.FontToken.largeScreenTitle)
                .foregroundStyle(NellPalette.textPrimary)
            Text("Unlock with your device's Face ID, Touch ID or passcode.")
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
                .multilineTextAlignment(.center)
            Button(authentication == nil ? "Unlock Nell" : "Authenticating…", action: unlock)
                .buttonStyle(.nellPrimary)
                .disabled(authentication != nil)
                .accessibilityIdentifier("privacy.unlock")
            if let error {
                Text(error)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Text("Workout timers continue. Locking does not delete your records.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: 450)
    }

    private func resetLock() {
        authentication?.invalidate()
        authentication = nil
        state.lock()
        error = nil
    }

    private func unlock() {
        guard phase == .active, locked, authentication == nil else { return }
        let context = LAContext()
        var reason: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &reason) else {
            error = "Device authentication is unavailable. Set up a device passcode in iPhone Settings, then try again."
            return
        }
        let id = state.begin()
        authentication = context
        error = nil
        Task { @MainActor in
            let success = (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: "Unlock your private Nell records")) == true
            guard state.finish(id, success: success) else { return }
            authentication = nil
            if !success {
                error = "Nell remains locked. Try again when ready."
            }
        }
    }
}

struct NellDevicePrivacyView: View {
    @AppStorage(NellPrivacyPreferences.lockKey) private var enabled = false
    @Environment(\.scenePhase) private var phase
    @State private var busy = false
    @State private var authContext: LAContext?
    @State private var message: String?

    var body: some View {
        NellScreen {
            NellMascotHero(pose: .guardian, title: "Screen privacy",
                           message: "Control access to your health information on this device.")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Label("App switcher protection", systemImage: "rectangle.on.rectangle.slash")
                        .font(Theme.FontToken.cardTitle)
                    Text("Nell covers its interface when the app is inactive, including when switching apps. This reduces exposure in app switcher previews; it does not prevent screenshots or screen recording while the app is open.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Label("App Lock", systemImage: "lock.shield")
                        .font(Theme.FontToken.cardTitle)
                    Toggle("Require device authentication", isOn: Binding(
                        get: { enabled }, set: { changeLock(to: $0) }))
                        .disabled(busy)
                        .accessibilityIdentifier("privacy.appLock")
                    Text("Optional. Require Face ID, Touch ID or your device passcode on launch and after returning from the background. Enabling or disabling requires device authentication.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    if let message {
                        Text(message)
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("What App Lock does not do").font(Theme.FontToken.cardTitle)
                    Text("It protects the interface, not a separate encrypted database. Keep your device secured. Lock Screen workout activities follow their own privacy settings. Previously transmitted AI information follows the provider's data policy.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
        }
        .navigationTitle("App lock and privacy")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase) { _, value in
            if value == .background {
                authContext?.invalidate()
                authContext = nil
                busy = false
            }
        }
    }

    private func changeLock(to value: Bool) {
        guard !busy, value != enabled else { return }
        let context = LAContext()
        var reason: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &reason) else {
            message = "Set a device passcode before changing this setting."
            return
        }
        busy = true
        authContext = context
        message = nil
        Task { @MainActor in
            let authenticated = (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: value ? "Enable App Lock in Nell" : "Disable App Lock in Nell")) == true
            guard authContext === context else { return }
            authContext = nil
            busy = false
            if authenticated {
                enabled = value
            } else {
                message = "The setting was not changed."
            }
        }
    }
}
