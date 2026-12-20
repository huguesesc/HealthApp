import Accessibility
import Observation
import SwiftUI
import UIKit

/// One gate per editable draft. A queued second tap sees the committed state
/// even before SwiftUI redraws. A failure unlocks the very same draft.
@MainActor
@Observable
final class NellManualSave {
    private let generation = NellLocalDataGeneration.current
    private var saving = false
    private(set) var saved = false
    private(set) var message: String?
    var blocked: Bool { saving || saved }

    func clearMessage() {
        message = nil
    }

    func submit(_ write: () throws -> Void) -> Bool {
        guard !blocked else { return false }
        guard generation == NellLocalDataGeneration.current else {
            message = "Local data changed. Reopen this form before saving."
            return false
        }
        saving = true
        defer { saving = false }
        do {
            try write()
            saved = true
            message = nil
            return true
        } catch let problem as NellDraftError {
            message = problem.message
        } catch let problem as NellMealDraftNumberError {
            message = problem.localizedDescription
        } catch let problem as NellPersonalHealthError {
            message = problem.localizedDescription
        } catch NellCheckedWriteError.pendingChanges {
            message = "Your draft is still here. Finish saving other changes, then try again."
        } catch is WorkoutWriteError {
            message = "The workout changed. Your draft is still here. Check the current movement before retrying."
        } catch {
            message = "Couldn’t save. Your draft is still here. Check available storage and try again."
        }
        return false
    }
}

struct NellRatingPicker: View {
    let title: String
    @Binding var value: Int?
    var maximum = 5

    var body: some View {
        Picker(title, selection: $value) {
            Text("Not recorded").tag(nil as Int?)
            ForEach(1...maximum, id: \.self) { rating in
                Text("\(rating) of \(maximum)").tag(Optional(rating))
            }
        }
        .pickerStyle(.menu)
        .frame(minHeight: NellLayout.minimumTouchTarget)
        .accessibilityHint("Optional rating. Choose Not recorded to leave it blank.")
    }
}

// A shell tab change replaces its whole navigation stack. Track each open
// draft separately, including sheets presented over another editor.
@MainActor
final class NellOpenDrafts {
    // A push hides the previous view without destroying its State. Keep its
    // draft protected until it is saved, discarded or the stack is released.
    private let tokens = NSHashTable<NSObject>.weakObjects()
    var hasChanges: Bool { !tokens.allObjects.isEmpty }

    func update(_ token: NSObject, dirty: Bool) {
        if dirty { tokens.add(token) } else { tokens.remove(token) }
    }
}

private struct NellOpenDraftsKey: EnvironmentKey {
    static let defaultValue: NellOpenDrafts? = nil
}

extension EnvironmentValues {
    var nellOpenDrafts: NellOpenDrafts? {
        get { self[NellOpenDraftsKey.self] }
        set { self[NellOpenDraftsKey.self] = newValue }
    }
}

@MainActor
private struct NellDraftProtection: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.nellOpenDrafts) private var drafts
    @State private var token = NSObject()
    @State private var confirming = false
    let dirty: Bool
    let closeTitle: String?
    let message: String?
    let editor: Bool

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(dirty)
            .background {
                if editor && dirty {
                    NellDismissAttempt { confirming = true }
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
            }
            .navigationBarBackButtonHidden(dirty)
            .toolbar {
                if dirty || closeTitle != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(closeTitle ?? "Cancel") {
                            if dirty { confirming = true } else { dismiss() }
                        }
                    }
                }
            }
            .accessibilityAction(.escape) {
                if dirty { confirming = true } else { dismiss() }
            }
            .confirmationDialog("Discard unsaved changes?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) {
                    drafts?.update(token, dirty: false)
                    dismiss()
                }
                Button("Keep editing", role: .cancel) {}
            }
            .safeAreaInset(edge: .bottom) {
                if let message {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(NellPalette.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.regularMaterial)
                        .accessibilityElement(children: .combine)
                }
            }
            .onChange(of: message) { _, value in
                if let value { AccessibilityNotification.Announcement(value).post() }
            }
            .onAppear { drafts?.update(token, dirty: dirty) }
            .onChange(of: dirty) { _, value in drafts?.update(token, dirty: value) }
            .onDisappear { if !editor { drafts?.update(token, dirty: false) } }
    }
}

extension View {
    @MainActor func protectDraft(_ dirty: Bool, closeTitle: String? = nil, message: String? = nil,
                                 editor: Bool = false) -> some View {
        modifier(NellDraftProtection(dirty: dirty, closeTitle: closeTitle, message: message, editor: editor))
    }
}

/// SwiftUI blocks an interactive dismissal but has no attempt callback on iOS 17.
/// Listen only while a dirty editor is visible inside a presented sheet.
private struct NellDismissAttempt: UIViewControllerRepresentable {
    let attempted: @MainActor () -> Void

    func makeUIViewController(context: Context) -> Observer { Observer() }

    func updateUIViewController(_ controller: Observer, context: Context) {
        controller.attempted = attempted
        controller.installIfPresented()
    }

    static func dismantleUIViewController(_ controller: Observer, coordinator: ()) {
        controller.restore()
    }

    final class Observer: UIViewController, UIAdaptivePresentationControllerDelegate {
        var attempted: (@MainActor () -> Void)?
        private weak var sheet: UIPresentationController?
        private weak var previous: (any UIAdaptivePresentationControllerDelegate)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            installIfPresented()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            restore()
        }

        func installIfPresented() {
            guard viewIfLoaded?.window != nil else { return }
            var host: UIViewController = self
            while let parent = host.parent { host = parent }
            guard host.presentingViewController != nil, let presentation = host.presentationController,
                  presentation.delegate !== self else { return }
            sheet = presentation
            previous = presentation.delegate
            presentation.delegate = self
        }

        func restore() {
            if let sheet, sheet.delegate === self { sheet.delegate = previous }
            sheet = nil
            previous = nil
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            false
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            attempted?()
        }
    }
}
