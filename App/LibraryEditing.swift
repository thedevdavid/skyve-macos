import SkyveCore
import SwiftUI

/// Edits the **Current playset** from the Mods and Assets tables, each change one
/// ``Core/editPlayset(named:_:)`` call, which applies it right away or as a **Pending apply**.
struct LibraryEditContext {
    let editing: PlaysetEditing
    /// The **Current playset**'s name, or `nil` when there is none to edit.
    let playsetName: String?
    /// Why the tables can't edit now, or `nil` when they can.
    let reason: String?
    /// Whether the game's and Skyve's files may be changed now, playset or not.
    let writeAccess: PlaysetWriteAccess

    init(model: AppModel, editing: PlaysetEditing) {
        self.editing = editing
        playsetName = model.playsets?.current?.name
        writeAccess = PlaysetWriteAccess(model.coexistence)
        reason = if model.playsets == nil {
            "Reading the playsets…"
        } else if playsetName == nil {
            "There is no current playset"
        } else {
            writeAccess.reason
        }
    }

    var isAllowed: Bool { reason == nil && !editing.isSaving }

    func run(_ edits: [PlaysetEdit]) {
        guard let playsetName, !edits.isEmpty else { return }
        Task { await editing.edit(playsetName, edits) }
    }
}

/// A table cell's checkbox whose change is one edit of the **Current playset**. A locked one,
/// for a **Required mod**, stays on.
struct LibraryEditToggle: View {
    let label: String
    let isOn: Bool
    var isLocked = false
    let context: LibraryEditContext
    let edits: (Bool) -> [PlaysetEdit]

    var body: some View {
        Toggle(label, isOn: Binding { isOn } set: { context.run(edits($0)) })
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(isLocked || !context.isAllowed)
            .help(isLocked ? "Required mods always stay on" : context.reason.map { "Editing is off: \($0)" } ?? "")
    }
}

extension View {
    /// Shows the last failed edit of the **Current playset** until it is dismissed.
    func libraryEditFailureAlert(_ editing: PlaysetEditing) -> some View {
        alert(
            "Couldn't make the change",
            isPresented: Binding(isPresent: Bindable(editing).failure),
            presenting: editing.failure
        ) { _ in
            Button("OK") {}
        } message: { failure in
            Text(failure)
        }
    }
}
