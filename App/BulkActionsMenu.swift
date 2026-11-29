import SkyveCore
import SwiftUI

/// The Mods and Assets toolbar's actions on the selected rows, or on every row the search and
/// filters show when none is selected, as Skyve's Actions menu: include, exclude, enable,
/// disable, exclude the switched-off mods, and copy the **Workshop ids**. Each change is one
/// edit of the **Current playset**; with Link Mod Assets on, a mod's package's assets follow it.
/// What each would do is ``RowList/actions``, worked out when the rows or selection change.
struct BulkActionsMenu<Row: LibraryRow>: View {
    let list: RowList<Row>
    let context: LibraryEditContext
    /// Asks to make these exclusions, after the player confirms.
    let requestExclusion: (BulkExclusion) -> Void

    var body: some View {
        let actions = list.actions
        Menu {
            Section(actions.scope) {
                Button("Include (\(actions.include.count))", systemImage: "checkmark.circle") { context.run(actions.include.edits) }
                    .disabled(actions.include.count == 0 || !context.isAllowed)
                Button("Exclude (\(actions.exclude.count))…", systemImage: "xmark.circle") {
                    requestExclusion(BulkExclusion(edits: actions.exclude.edits, description: "Exclude \(actions.exclude.count) from the current playset?"))
                }
                .disabled(actions.exclude.count == 0 || !context.isAllowed)
                if actions.offersEnabled {
                    Divider()
                    Button("Enable (\(actions.enable.count))", systemImage: "power") { context.run(actions.enable) }
                        .disabled(actions.enable.isEmpty || !context.isAllowed)
                    Button("Disable (\(actions.disable.count))", systemImage: "poweroff") { context.run(actions.disable) }
                        .disabled(actions.disable.isEmpty || !context.isAllowed)
                    Button("Exclude the Disabled (\(actions.switchedOff.count))…", systemImage: "xmark.circle") {
                        requestExclusion(BulkExclusion(edits: actions.switchedOff.edits, description: "Exclude \(actions.switchedOff.count) disabled mods from the current playset?"))
                    }
                    .disabled(actions.switchedOff.count == 0 || !context.isAllowed)
                }
                Divider()
                Button("Copy Workshop IDs (\(actions.workshopIDs.count))", systemImage: "doc.on.doc") {
                    Clipboard.copy(actions.workshopIDs.map(\.description))
                }
                .disabled(actions.workshopIDs.isEmpty)
            }
        } label: {
            Label("Actions", systemImage: "ellipsis")
        }
        .help(context.reason.map { "Editing is off: \($0)" } ?? "Act on the selected rows, or on every row shown")
    }
}

/// Exclusions from the toolbar's actions, which the player confirms first.
struct BulkExclusion {
    let edits: [PlaysetEdit]
    let description: String
}
