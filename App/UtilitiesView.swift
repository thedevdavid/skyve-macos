import SkyveCore
import SwiftUI

/// Skyve's local tools as grouped forms, in two columns when the window is wide enough: the log
/// bundle, lists of Workshop items from a collection or a file, and Skyve's cleanup after a stub
/// run in the first; Skyve's resets and what cleanup would remove, with buttons that move it to
/// the Trash, in the second. Reload All Data is the toolbar's, and View > Refresh (⌘R) runs it.
/// The buttons that write the game's or Skyve's files, or move them, are disabled, with the
/// reason, in **Read-only mode**.
struct UtilitiesView: View {
    let model: AppModel
    @State private var preview: CleanupPreview?
    @State private var isAskingSteam = false

    private var workshop: WorkshopUpdatesModel { .shared(for: model.core) }
    private var isReloading: Bool { model.isReloadingAll || isAskingSteam }

    var body: some View {
        FormColumns {
            ReloadAllProblem(model: model)
            LogBundleSection(core: model.core)
            WorkshopListsSection(model: model)
            StubCleanupSection(model: model)
        } trailing: {
            if let preview {
                CleanupSections(preview: preview, core: model.core, coexistence: model.coexistence, compatibility: model.compatibility) {
                    let fresh = await model.core.cleanupPreview()
                    if fresh != self.preview { self.preview = fresh }
                }
            } else {
                Section("Cleanup") {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Utilities")
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                ReloadAllButton(isReloading: isReloading) { Task { await reloadAll() } }
            }
        }
        .sectionCommands(isReloading ? [] : [.refresh])
        .onSectionCommand { command in
            if command == .refresh, !isReloading { Task { await reloadAll() } }
        }
        .task(id: model.previewRevision) {
            let fresh = await model.core.cleanupPreview()
            if fresh != preview { preview = fresh }
        }
    }

    /// Skyve's Reload All Data: everything read again as at launch, Steam's item details
    /// included.
    private func reloadAll() async {
        model.reloadAll()
        isAskingSteam = true
        defer { isAskingSteam = false }
        await CupertinoModel.shared(for: model.core).reload()
        await workshop.refresh()
        await model.compatibility.rebuild()
    }
}
