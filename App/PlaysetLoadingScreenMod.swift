import SkyveCore
import SwiftUI

/// The playset's Loading Screen Mod settings, as Skyve's playset settings edit them: load the
/// enabled assets, load the used assets, and skip the prefabs a file lists. Each change is one
/// edit, which an **Apply** of the playset copies into `LoadingScreenModRevisited.xml` when the
/// game data folder has it. In **Read-only mode** the controls are disabled.
struct PlaysetLoadingScreenModView: View {
    let playset: Playset
    let editing: PlaysetEditing
    let access: PlaysetWriteAccess
    @Environment(\.shownPath) private var shownPath
    @State private var isChoosingSkipFile = false
    @State private var optimistic = OptimisticEdits()

    /// The settings as the controls show them: with any change still saving.
    private var settings: LoadingScreenModSettings {
        optimistic.value(Self.settingsKey, saved: playset.loadingScreenModSettings ?? .skyveDefault)
    }

    private static let settingsKey = "loadingScreenModSettings"

    var body: some View {
        Form {
            Section {
                Toggle("Load enabled assets", isOn: flag(\.loadEnabled))
                    .accessibilityLabel("Load enabled assets")
                Toggle("Load used assets", isOn: flag(\.loadUsed))
                    .accessibilityLabel("Load used assets")
                Toggle("Skip the prefabs a file lists", isOn: flag(\.useSkipFile))
                    .accessibilityLabel("Skip the prefabs a file lists")
                LabeledContent("Skip file") {
                    HStack {
                        Text(settings.skipFile.map { shownPath(URL(filePath: $0)) } ?? "None")
                            .foregroundStyle(settings.skipFile == nil ? .secondary : .primary)
                            .textSelection(.enabled)
                        Button("Choose…") { isChoosingSkipFile = true }
                        if settings.skipFile != nil {
                            Button("Clear") { set { $0.skipFile = nil } }
                        }
                    }
                }
                .disabled(!settings.useSkipFile)
            } footer: {
                Text("Applying the playset copies these into Loading Screen Mod's settings, when its LoadingScreenModRevisited.xml is in the game data folder.")
            }
            .disabled(!access.isAllowed || editing.isSaving)
            .help(access.help(otherwise: "Saved in the playset file"))
        }
        .formStyle(.grouped)
        .onChange(of: playset) { optimistic.reset() }
        .fileImporter(isPresented: $isChoosingSkipFile, allowedContentTypes: [.plainText]) { result in
            guard case .success(let file) = result else { return }
            let path = editing.core.gamePath(ofSkipFile: file)
            set { $0.skipFile = path }
        }
    }

    private func flag(_ key: WritableKeyPath<LoadingScreenModSettings, Bool>) -> Binding<Bool> {
        Binding { settings[keyPath: key] } set: { isOn in set { $0[keyPath: key] = isOn } }
    }

    private func set(_ change: (inout LoadingScreenModSettings) -> Void) {
        var changed = settings
        change(&changed)
        let name = playset.name
        optimistic.set(Self.settingsKey, to: changed) { await editing.edit(name, [.setLoadingScreenModSettings(changed)]) }
    }
}
