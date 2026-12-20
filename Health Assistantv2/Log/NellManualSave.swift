import Accessibility
import Observation
import SwiftUI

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
    private var ids = Set<UUID>()
    var hasChanges: Bool { !ids.isEmpty }
    func update(_ id: UUID, dirty: Bool) {
        if dirty { ids.insert(id) } else { ids.remove(id) }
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

private struct NellDraftProtection: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.nellOpenDrafts) private var drafts
    @State private var id = UUID()
    @State private var confirming = false
    let dirty: Bool
    let closeTitle: String?
    let message: String?

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(dirty)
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
            .confirmationDialog("Discard unsaved changes?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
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
            .onAppear { drafts?.update(id, dirty: dirty) }
            .onChange(of: dirty) { _, value in drafts?.update(id, dirty: value) }
            .onDisappear { drafts?.update(id, dirty: false) }
    }
}

extension View {
    @MainActor func protectDraft(_ dirty: Bool, closeTitle: String? = nil, message: String? = nil) -> some View {
        modifier(NellDraftProtection(dirty: dirty, closeTitle: closeTitle, message: message))
    }
}
