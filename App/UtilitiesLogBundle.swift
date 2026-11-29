import AppKit
import SkyveCore
import SwiftUI

/// Builds the log bundle and saves it where the player chooses, outside every root.
struct LogBundleSection: View {
    let core: Core
    @State private var isSaving = false
    @State private var failure: String?

    var body: some View {
        Section {
            LabeledContent {
                Button("Save Log Bundle…") {
                    Task { await save() }
                }
                .disabled(isSaving)
            } label: {
                Text("Log bundle")
                Text("A zip of the game's, the Companion mod's, the mods' and Steam's logs with a summary. Home paths, usernames and Steam ids are taken out.")
            }
            if isSaving { ProgressView("Collecting logs…") }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
    }

    private func save() async {
        failure = nil
        guard let url = await SavePanel.chooseFile(named: LogBundle.suggestedFileName(at: .now), type: .zip) else { return }
        isSaving = true
        defer { isSaving = false }
        do throws(ExportFailure) {
            try await core.saveLogBundle(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            failure = error.description
        }
    }
}
