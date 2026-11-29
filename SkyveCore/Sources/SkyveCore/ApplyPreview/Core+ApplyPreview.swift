import Foundation

/// The exact change an **Apply** of one **Playset** would make to each file it writes,
/// computed in memory. Nothing is written.
public struct ApplyPreview: Sendable, Equatable {
    public var playsetName: String
    /// One entry per file the apply would write, in the order it writes them: `CurrentPlayset`,
    /// `DlcConfig.xml`, `ModConfig.xml`, `userGameState.cgs`, `AssetConfig.xml`, then the
    /// Loading Screen Mod settings when `LoadingScreenModRevisited.xml` exists.
    public var files: [FilePreview]
    /// The game paths of the **Required mods** forced **Included** and **Enabled** although the
    /// playset leaves them off.
    public var forcedRequiredMods: [String]
    /// The playset's mods with no installed **Mod** at their path, which the apply skips. Unlike
    /// ``PlaysetMod/isMissing``, this includes an entry whose **Package** is installed but holds
    /// no mod.
    public var missingMods: [PlaysetMod]
    /// The playset's assets with no installed **Asset** at their path, which the apply skips.
    public var missingAssets: [PlaysetAsset]
    /// **Game-side files** that exist but can't be read. They have no preview: an apply would
    /// have to rebuild them from empty.
    public var unreadableFiles: [GameSideFileProblem]

    /// The preview of one file, or `nil` when the apply doesn't write it.
    public func file(_ file: PreviewedFile) -> FilePreview? {
        files.first { $0.file == file }
    }

    /// Whether every file would stay byte-identical, so none would be rewritten.
    public var changesNothing: Bool {
        files.allSatisfy { $0.write == .unchanged }
    }
}

/// A file an **Apply** writes.
public enum PreviewedFile: Sendable, Hashable, CustomStringConvertible {
    /// `Skyve/CurrentPlayset`, which names the **Current playset**.
    case currentPlayset
    case gameSide(GameSideFile)
    /// `LoadingScreenModRevisited.xml` in the **Game data folder**.
    case loadingScreenModSettings

    /// The path inside the **Game data folder**.
    public var relativePath: String {
        switch self {
        case .currentPlayset: "Skyve/CurrentPlayset"
        case .gameSide(let file): file.relativePath
        case .loadingScreenModSettings: "LoadingScreenModRevisited.xml"
        }
    }

    public var description: String { relativePath }
}

/// What an **Apply** would do to one file.
public struct FilePreview: Sendable, Equatable {
    public var file: PreviewedFile
    /// The entries that would be added, removed or changed, in file order.
    public var changes: [EntryChange]
    /// The exact bytes that would be written, or `.unchanged` when the file would stay
    /// byte-identical and so would not be rewritten.
    public var write: FileWrite
}

/// One entry of a file that an **Apply** would add, remove or change.
///
/// The key and values are as the player reads them: a mod's game path with `included` or
/// `excluded`, or `enabled`, `disabled` or `no flag`; an asset's excluded path; a DLC app id;
/// a setting's name and value.
public struct EntryChange: Sendable, Hashable, CustomStringConvertible {
    public var key: String
    /// `nil` when the entry would be added.
    public var before: String?
    /// `nil` when the entry would be removed.
    public var after: String?

    public init(key: String, before: String?, after: String?) {
        self.key = key
        self.before = before
        self.after = after
    }

    public var description: String {
        "\(key): \(before ?? "(none)") → \(after ?? "(none)")"
    }
}

extension Core {
    /// The **Apply preview** of the playset with this name, compared ignoring case as Skyve
    /// does, or `nil` when there is no such playset. It never writes.
    public func applyPreview(ofPlaysetNamed name: String) async -> ApplyPreview? {
        await applyPreview(ofPlaysetNamed: name, leavingOut: [])
    }

    /// The **Apply preview** of the playset with the entries of some installed mods and assets
    /// left out and others added, named by their game paths, as a **Troubleshooting session**
    /// round changes it (``Playset/adjust(leavingOut:addingIn:library:game:)``).
    func applyPreview(ofPlaysetNamed name: String, leavingOut leftOut: Set<String>, addingIn added: Set<String> = []) async -> ApplyPreview? {
        let files = GameSideFiles(gameData: roots.gameData)
        let library = LibraryScan(roots: roots).library().joined(with: files)
        let playsets = PlaysetsReader(roots: roots, library: LibraryIndex(library)).read()
        guard var playset = playsets.playsets.first(where: { PlaysetsReader.sameName($0.name, name) }) else { return nil }
        playset.adjust(leavingOut: leftOut, addingIn: added, library: library, game: PathTokens(roots.seenByGame))
        return ApplySequence(roots: roots, library: library, files: files, playset: playset, enabledFollowsIncluded: writeGate.enabledFollowsIncluded.isOn).preview()
    }
}
