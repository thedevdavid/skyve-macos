import SkyveCore
import SwiftUI

/// The **Apply preview** of one **Playset**: the Apply button and the playset's missing Workshop
/// items, then one section per file, computed again when the **Game-side files** or the playset
/// change. In **Read-only mode** the button is disabled and shows the reason.
struct ApplyPreviewView: View {
    let model: AppModel
    let playset: Playset

    private var playsetName: String { playset.name }
    @State private var result: PreviewResult = .loading

    var body: some View {
        Group {
            switch result {
            case .loading:
                ProgressView()
            case .noSuchPlayset:
                ContentUnavailableView("No playset named \(playsetName)", systemImage: "questionmark.folder")
            case .ready(let preview):
                PreviewForm(model: model, playset: playset, preview: preview)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: PreviewKey(name: playsetName, revision: model.previewRevision)) {
            result = await model.core.applyPreview(ofPlaysetNamed: playsetName).map(PreviewResult.ready) ?? .noSuchPlayset
        }
    }
}

private enum PreviewResult {
    case loading
    case noSuchPlayset
    case ready(ApplyPreview)
}

private struct PreviewKey: Hashable {
    let name: String
    let revision: Int
}

private struct PreviewForm: View {
    let model: AppModel
    let playset: Playset
    let preview: ApplyPreview

    var body: some View {
        Form {
            Section {
                if preview.changesNothing {
                    Label("No changes: every file already matches this playset", systemImage: "checkmark.circle")
                } else {
                    Label("Applying would rewrite \(preview.files.count { $0.write != .unchanged }) files", systemImage: "pencil.circle")
                }
                ApplyButton(model: model, playsetName: preview.playsetName)
                PlaysetMissingSubscribe(playset: playset, model: model)
            }
            ApplyPreviewSections(preview: preview)
        }
        .formStyle(.grouped)
    }
}

/// An **Apply preview**'s sections for a `Form`: each file's changes, then the forced
/// **Required mods**, the dropped **Phantom exclusions**, the missing entries and the files
/// that couldn't be read.
struct ApplyPreviewSections: View {
    let preview: ApplyPreview

    var body: some View {
        Group {
            ForEach(preview.files, id: \.file) { file in
                FileSection(file: file)
            }
            if !preview.forcedRequiredMods.isEmpty {
                PathSection(title: "Required mods forced on", paths: preview.forcedRequiredMods)
            }
            if !preview.missingMods.isEmpty || !preview.missingAssets.isEmpty {
                PathSection(
                    title: "Missing, so not applied",
                    paths: preview.missingMods.map(\.relativePath) + preview.missingAssets.map(\.relativePath)
                )
            }
            if !preview.unreadableFiles.isEmpty {
                Section("Not previewed") {
                    ForEach(preview.unreadableFiles, id: \.file) { problem in
                        Label(problem.description, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }
}

private struct FileSection: View {
    let file: FilePreview

    var body: some View {
        Section {
            if file.write == .unchanged {
                Text("Unchanged, not rewritten")
                    .foregroundStyle(.secondary)
            } else if file.changes.isEmpty {
                Text("Rewritten with the same entries")
                    .foregroundStyle(.secondary)
            }
            ForEach(file.changes, id: \.self) { change in
                ChangeRow(change: change)
            }
        } header: {
            Text(file.file.relativePath)
        }
    }
}

private struct ChangeRow: View {
    let change: EntryChange

    var body: some View {
        LabeledContent {
            Text("\(change.before ?? "none") → \(change.after ?? "removed")")
                .foregroundStyle(.secondary)
        } label: {
            Text(change.key)
                .lineLimit(1)
                .truncationMode(.head)
                .help(change.key)
        }
        // No accessibility modifier on a LabeledContent (see #43): it already reads its label and
        // value together, and a modifier here sends SwiftUI's accessibility code into a recursion.
    }
}

private struct PathSection: View {
    let title: String
    let paths: [String]

    var body: some View {
        Section(title) {
            ForEach(paths, id: \.self) { path in
                Text(path)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(path)
            }
        }
    }
}

/// Applies the playset, or records a **Pending apply** while the game or Skyve.exe runs.
/// Disabled with the gate's reason while the app is in **Read-only mode**.
private struct ApplyButton: View {
    let model: AppModel
    let playsetName: String
    @Environment(AppRouter.self) private var router
    @State private var isApplying = false
    @State private var outcome: String?

    var body: some View {
        HStack {
            Button("Apply") {
                Task { await apply() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.coexistence.refusesWrites || isApplying)
            .help(model.coexistence.writeHelp(otherwise: "Writes the game-side files this preview lists"))
            if let outcome {
                Text(outcome)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func apply() async {
        isApplying = true
        defer { isApplying = false }
        do throws(ApplyFailure) {
            let result = try await model.core.apply(playsetNamed: playsetName)
            // The player's own apply replaces any request a link held.
            router.clearMakeCurrentRequest()
            switch result {
            case .applied: outcome = "Applied"
            case .pending: outcome = "Pending: applies once the game and Skyve.exe have quit"
            }
        } catch {
            outcome = error.message
        }
    }
}
