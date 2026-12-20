import Foundation
import SwiftData
import SwiftUI

/// The baseline stays in State alongside the working copy. A parent redraw or
/// a query refresh must never rebase an open form onto newer stored values.
struct NellEdit<Value: Equatable & Sendable>: Sendable {
    let original: Value
    var draft: Value
    var isDirty: Bool { draft != original }

    init(_ value: Value) {
        original = value
        draft = value
    }
}

extension String {
    /// Leave untouched text (including whitespace in saved instructions) intact.
    func editorText(replacing old: String?) -> String? {
        if self == (old ?? "") { return old }
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension HealthDataRepository {
    /// Compare both the registered object and a fresh read. A second context
    /// may have saved while this form was open. Never recreate a missing row.
    func editorRecord<Model: PersistentModel, Value: Equatable & Sendable>(
        _ edit: NellEdit<Value>,
        fetch: (ModelContext) throws -> Model?,
        snapshot: (Model?) -> Value
    ) throws -> Model? {
        let local = try fetch(context)
        let reader = ModelContext(context.container)
        let stored = try fetch(reader)
        guard snapshot(local) == edit.original, snapshot(stored) == edit.original else {
            throw NellDraftError("The saved record changed. Your draft is still here. Reopen to review the latest version.")
        }
        return local
    }
}

@MainActor
private struct NellEditorActions<Value: Equatable & Sendable>: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @State private var submission = NellManualSave()
    let edit: NellEdit<Value>
    let sheet: Bool
    let title: String
    let save: @MainActor () throws -> Void

    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(title) {
                        if submission.submit({ try save() }) { dismiss() }
                    }
                    .disabled(!edit.isDirty || submission.blocked)
                }
            }
            .protectDraft(edit.isDirty && !submission.saved, closeTitle: sheet ? "Cancel" : nil,
                          message: submission.message, editor: true)
            .onChange(of: edit.draft) { submission.clearMessage() }
    }
}

extension View {
    @MainActor
    func editorActions<Value: Equatable & Sendable>(
        _ edit: NellEdit<Value>, sheet: Bool = false, title: String = "Save",
        save: @escaping @MainActor () throws -> Void
    ) -> some View {
        modifier(NellEditorActions(edit: edit, sheet: sheet, title: title, save: save))
    }
}

/// Missing targets stay visibly unset until the user chooses a value.
struct NellOptionalStepper: View {
    let title: String
    @Binding var value: Int?
    let range: ClosedRange<Int>
    var step = 1
    var unit = ""

    var body: some View {
        Stepper(onIncrement: {
            if let value {
                if value < range.upperBound { self.value = min(value + step, range.upperBound) }
            } else {
                value = range.lowerBound
            }
        }, onDecrement: {
            if let value {
                self.value = value > range.lowerBound ? max(range.lowerBound, value - step) : nil
            }
        }) {
            VStack(alignment: .leading) {
                Text(title)
                Text(value.map { "\($0)\(unit)" } ?? "Not set")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(value.map { "\($0)\(unit)" } ?? "Not set")
        .accessibilityHint("Decrease below the minimum to clear this value.")
    }
}
