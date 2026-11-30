import Foundation

/// What the player asks to move to the Trash from the Mods or Assets table, as Skyve's Delete
/// does: a whole installed **Package**, or one **Asset** file of a local package.
public enum TrashTarget: Sendable, Hashable {
    case package(Package.ID)
    /// An **Asset** of a local mod or local asset package, by its path (``Asset/path``). Only
    /// that file moves.
    case localAsset(path: String)
}

/// What ``Core/moveToTrash(_:trash:)`` moved to the Trash, and what it left.
public struct LibraryTrashOutcome: Sendable, Equatable {
    public var moved: [TrashedItem]
    /// What it was asked to move but left where it is, each with the reason.
    public var failed: [UntrashedItem]
}

extension Package {
    /// Why this package stays out of the Trash, or `nil` when it may move: the game's own mods
    /// and the **Required mods** stay installed. ``Core/moveToTrash(_:trash:)`` refuses such a
    /// package, and the app offers none of its rows.
    public var reasonKeptFromTrash: String? {
        if source == .gameMods { return "it is one of the game's own mods" }
        if isRequired { return "it is a required mod, which must stay installed" }
        return nil
    }
}

extension Core {
    /// Moves installed **Packages**, or single local **Assets**, to `trash`, as Skyve's Delete
    /// does, except that nothing is deleted for good. The library is scanned again first, and
    /// each target must still be installed:
    /// - a Workshop package's folder moves out of the **Workshop folder**, and its subscription
    ///   stays, as in Skyve;
    /// - a local mod's folder, or one of its asset files, moves out of `Addons/Mods`, and a
    ///   local asset package's folder, or one of its asset files, out of `Addons/Assets`.
    ///
    /// The game's own mods and the **Required mods**, the **Companion mod** among them, never
    /// move. Nothing moves while Skyve.exe or the game runs; one that starts part way leaves the
    /// rest. In **Read-only mode** it refuses and moves nothing. The app passes ``SystemTrash``.
    public func moveToTrash(_ targets: [TrashTarget], trash: some Trash) async throws(WriteFailure) -> LibraryTrashOutcome {
        try await writeGate.serialWrites.run {
            await Result { () async throws(WriteFailure) in try await moveToTrashNow(targets, trash: trash) }
        }.get()
    }

    private func moveToTrashNow(_ targets: [TrashTarget], trash: some Trash) async throws(WriteFailure) -> LibraryTrashOutcome {
        try await writeGate.authorizeWrite(probe: processProbe, whileGameRuns: false)
        let packages = LibraryScan(roots: roots).library().packages
        var planned: [PlannedTrash] = []
        var failed: [UntrashedItem] = []
        for target in targets {
            switch target {
            case .package(let id):
                guard let package = packages.first(where: { $0.id == id }) else {
                    failed.append(UntrashedItem(item: Self.placeholder(for: id), reason: "it is no longer installed"))
                    continue
                }
                if let reason = package.reasonKeptFromTrash {
                    failed.append(UntrashedItem(item: package.folder, reason: reason))
                    continue
                }
                planned.append(PlannedTrash(item: package.folder, allowedIn: sourceFolder(of: package)))
            case .localAsset(let path):
                let isLocal: (Package) -> Bool = { $0.source == .localAssets || $0.source == .localMods }
                guard let package = packages.first(where: { isLocal($0) && $0.assets.contains { $0.path == path } }) else {
                    failed.append(UntrashedItem(item: URL(filePath: path), reason: "no local asset is installed there"))
                    continue
                }
                // Bounded by the source folder itself, so an asset in a linked folder elsewhere stays.
                planned.append(PlannedTrash(item: URL(filePath: path), allowedIn: sourceFolder(of: package)))
            }
        }
        let moves = try await writeGate.moveToTrash(planned, trash: trash, probe: processProbe, whileGameRuns: false)
        return LibraryTrashOutcome(moved: moves.moved, failed: failed + moves.failed)
    }

    /// What a failure names for a package that isn't installed: its **Workshop id** or path.
    private static func placeholder(for id: Package.ID) -> URL {
        switch id {
        case .workshop(let id): URL(filePath: id.description)
        case .local(let path): URL(filePath: path)
        }
    }

    /// The folder a package lies in, which it must stay strictly inside.
    private func sourceFolder(of package: Package) -> URL {
        switch package.source {
        case .workshop: roots.workshop
        case .localMods: roots.gameData.appending(path: GamePaths.localModsFolder, directoryHint: .isDirectory)
        case .localAssets: roots.gameData.appending(path: GamePaths.localAssetsFolder, directoryHint: .isDirectory)
        case .gameMods: package.folder
        }
    }
}
