import SkyveCore
import SwiftUI

/// Skyve's local tools as one grouped form: the log bundle, lists of Workshop items from a
/// collection or a file, Skyve's resets, what cleanup would remove, with buttons that move it to
/// the Trash, and Skyve's cleanup after a stub run. Reload All Data is the toolbar's, on ⌘R. The
/// buttons that write the game's or Skyve's files, or move them, are disabled, with the reason,
/// in **Read-only mode**.
struct UtilitiesView: View {
    let model: AppModel
    @State private var preview: CleanupPreview?

    var body: some View {
        Form {
            ReloadAllProblem(model: model)
            LogBundleSection(core: model.core)
            WorkshopListsSection(model: model)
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
            StubCleanupSection(model: model)
        }
        .formStyle(.grouped)
        .navigationTitle("Utilities")
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                ReloadAllButton(model: model)
            }
        }
        .task(id: model.previewRevision) {
            let fresh = await model.core.cleanupPreview()
            if fresh != preview { preview = fresh }
        }
    }
}
