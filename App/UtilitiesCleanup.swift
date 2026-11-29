import AppKit
import SkyveCore
import SwiftUI

/// The resets section, which moves caches to the Trash through the cleanup's own button, and
/// what a cleanup would remove, one row per item, with its Trash and download buttons.
struct CleanupSections: View {
    let preview: CleanupPreview
    let core: Core
    let coexistence: Coexistence?
    let compatibility: CompatibilityModel
    /// Reads the preview again after a move.
    let reload: () async -> Void
    @State private var outcome: CleanupOutcome?
    @Environment(\.shownPath) private var shownPath
    @State private var failure: String?
    @State private var isMoving = false

    private var workshop: WorkshopUpdatesModel { .shared(for: core) }

    private var trashButton: TrashButton.Context {
        TrashButton.Context(coexistence: coexistence, isMoving: isMoving) { items in await moveToTrash(items) }
    }

    var body: some View {
        ResetsSection(compatibility: compatibility, caches: preview.caches, trash: trashButton) {
            await workshop.reload()
            await compatibility.rebuild()
        }
        Section {
            LabeledContent("A cleanup would free") {
                Text(preview.cleanupSize, format: .byteCount(style: .file))
            }
            if rows.isEmpty {
                Label("Nothing to clean up", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
            // Each row's name, kind and place, its size, and Show in Finder in its context menu.
            ForEach(rows) { row in
                LabeledContent {
                    if let size = row.size {
                        Text(size, format: .byteCount(style: .file))
                    }
                } label: {
                    Text(row.name)
                        .textSelection(.enabled)
                        .help(row.detail)
                    Text("\(row.kind.title) · \(row.detail)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.kind.detail)
                }
                .contextMenu {
                    if let url = row.url {
                        Button("Show in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                }
            }
            if isMoving { ProgressView("Moving to the Trash…") }
            if let outcome {
                Label("Moved \(outcome.moved.count) to the Trash", systemImage: "trash")
                ForEach(outcome.failed, id: \.item) { item in
                    Label("Left \(item.item.lastPathComponent): \(item.reason)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let error = workshop.commandError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        } header: {
            Text("Cleanup")
        } footer: {
            VStack(alignment: .trailing) {
                Text("Removing moves to the Trash; nothing is deleted for good.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !rows.isEmpty {
                    actions
                }
            }
        }
    }

    /// Each kind's own button: the folders and copies move to the Trash, the missing downloads
    /// are asked of Steam.
    private var actions: some View {
        HStack {
            if !preview.missingDownloads.isEmpty {
                Button("Download All") {
                    Task { await workshop.run(WorkshopSteamCommand.redownload(preview.missingDownloads)) }
                }
                .help("Asks Steam to download them")
            }
            if !preview.leftoverFolders.isEmpty {
                TrashButton(title: "Move Leftover Folders to Trash", items: preview.leftoverFolders.map(\.url), context: trashButton)
            }
            if !preview.duplicateAssets.isEmpty {
                TrashButton(title: "Move Extra Copies to Trash", items: preview.duplicateAssets.flatMap(\.removable), context: trashButton)
            }
            if !preview.unusedLocalAssets.isEmpty {
                TrashButton(title: "Move Unused Assets to Trash", items: preview.unusedLocalAssets.map(\.url), context: trashButton)
            }
        }
    }

    private var rows: [CleanupRow] {
        preview.leftoverFolders.map { CleanupRow(candidate: $0, kind: .leftoverFolder, shownPath: shownPath) }
            + preview.missingDownloads.map { id in
                CleanupRow(id: "missing \(id.description)", kind: .missingDownload, name: "Workshop id \(id.description)", detail: "No folder", size: nil, url: nil)
            }
            + preview.duplicateAssets.map { duplicate in
                CleanupRow(
                    id: "duplicate \(duplicate.id.path)",
                    kind: .duplicateAsset,
                    name: duplicate.fileName,
                    detail: "Keeps \(shownPath(duplicate.kept)), removes \(duplicate.removable.count)",
                    size: duplicate.removableSize,
                    url: nil
                )
            }
            + preview.unusedLocalAssets.map { CleanupRow(candidate: $0, kind: .unusedLocalAsset, shownPath: shownPath) }
    }

    private func moveToTrash(_ items: [URL]) async {
        isMoving = true
        defer { isMoving = false }
        do {
            outcome = try await core.cleanUp(items, trash: AppSetup.current.trash)
            failure = nil
        } catch {
            outcome = nil
            failure = error.message
        }
        await reload()
    }
}

/// One item a cleanup lists.
private struct CleanupRow: Identifiable {
    enum Kind {
        case leftoverFolder, missingDownload, duplicateAsset, unusedLocalAsset

        var title: String {
            switch self {
            case .leftoverFolder: "Leftover Workshop folder"
            case .missingDownload: "Missing download"
            case .duplicateAsset: "Duplicate asset"
            case .unusedLocalAsset: "Unused local asset"
            }
        }

        var detail: String {
            switch self {
            case .leftoverFolder: "Folders of Workshop packages that are no longer subscribed. Skyve's cleanup deletes them."
            case .missingDownload: "Subscribed Workshop ids with no folder. Skyve's cleanup downloads them again."
            case .duplicateAsset: "The same asset file in more than one place. Workshop copies are always kept. This is this app's own check."
            case .unusedLocalAsset: "Assets in Addons/Assets that no playset includes. This is this app's own check."
            }
        }
    }

    let id: String
    let kind: Kind
    let name: String
    let detail: String
    let size: Int64?
    /// What Show in Finder selects, for the rows that are a file or folder.
    let url: URL?

    init(id: String, kind: Kind, name: String, detail: String, size: Int64?, url: URL?) {
        self.id = id
        self.kind = kind
        self.name = name
        self.detail = detail
        self.size = size
        self.url = url
    }

    init(candidate: CleanupCandidate, kind: Kind, shownPath: ShownPath) {
        self.init(
            id: "\(kind) \(candidate.url.path)",
            kind: kind,
            name: candidate.workshopID.map { "Workshop package \($0.description)" } ?? candidate.url.lastPathComponent,
            detail: shownPath(candidate.url),
            size: candidate.size,
            url: candidate.url
        )
    }
}

/// Moves a list of items to the Trash, after the player confirms.
struct TrashButton: View {
    struct Context {
        let coexistence: Coexistence?
        let isMoving: Bool
        let move: ([URL]) async -> Void
    }

    let title: String
    let items: [URL]
    let context: Context
    @State private var isConfirming = false

    var body: some View {
        Button(title, systemImage: "trash") { isConfirming = true }
            .disabled(context.coexistence.refusesWrites || context.isMoving || items.isEmpty)
            .help(context.coexistence.writeHelp(otherwise: "Moves \(items.count) items to the Trash"))
            .confirmationDialog("Move \(items.count) items to the Trash?", isPresented: $isConfirming) {
                Button("Move to Trash", role: .destructive) {
                    Task { await context.move(items) }
                }
            } message: {
                Text("They can be put back from the Trash.")
            }
    }
}
