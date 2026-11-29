import SkyveCore
import SwiftUI

/// Skyve's Reload All Data, the Utilities toolbar's button on ⌘R: everything read again as at
/// launch, Steam's item details included.
struct ReloadAllButton: View {
    let model: AppModel
    @State private var isAskingSteam = false

    private var workshop: WorkshopUpdatesModel { .shared(for: model.core) }

    var body: some View {
        Button("Reload All Data", systemImage: "arrow.clockwise") {
            Task { await reload() }
        }
        .labelStyle(.titleAndIcon)
        .keyboardShortcut("r")
        .disabled(isReloading)
        .help("Reads the library, playsets, game files and Compatibility report again, and asks Steam for the items' details, as at launch")
    }

    private var isReloading: Bool { model.isReloadingAll || isAskingSteam }

    private func reload() async {
        model.reloadAll()
        isAskingSteam = true
        defer { isAskingSteam = false }
        await workshop.refresh()
        await model.compatibility.rebuild()
    }
}

/// While everything reloads, and when Steam's item details couldn't be fetched, a section
/// that says so on top of the Utilities form.
struct ReloadAllProblem: View {
    let model: AppModel

    private var workshop: WorkshopUpdatesModel { .shared(for: model.core) }

    var body: some View {
        if model.isReloadingAll || workshop.refreshError != nil {
            Section {
                if model.isReloadingAll {
                    ProgressView("Reloading…")
                }
                if let error = workshop.refreshError {
                    Label("Steam's item details couldn't be fetched: \(error)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}
