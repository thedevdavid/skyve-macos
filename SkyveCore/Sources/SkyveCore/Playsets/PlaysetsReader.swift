import Foundation

/// Reads the playsets, `CurrentPlayset` and Wine Skyve's saved playset. It only ever reads.
struct PlaysetsReader {
    var roots: Roots
    /// The installed **Packages**, to mark entries whose packages are missing.
    var library: LibraryIndex

    func read() -> Playsets {
        let currentName = Self.currentPlaysetName(in: roots)
        var problems: [PlaysetProblem] = []
        var playsets: [Playset] = []

        for file in Self.playsetFiles(in: roots) {
            do {
                playsets.append(try playset(at: file, currentName: currentName))
            } catch {
                problems.append(PlaysetProblem(file: file, message: "Couldn't read this playset: \(error)"))
            }
        }
        playsets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        var notices: [PlaysetNotice] = []
        for session in WineSkyveSessions(bottles: roots.crossOverBottles).read() {
            switch session {
            case .saved(let bottle, let playset):
                if !Self.sameName(playset, currentName) {
                    notices.append(.wineSkyveCurrentPlaysetDiffers(bottle: bottle, wineSkyvePlayset: playset, currentPlayset: currentName))
                }
            case .unreadable(let file, let message):
                problems.append(PlaysetProblem(file: file, message: message))
            }
        }

        return Playsets(playsets: playsets, currentPlaysetName: currentName, notices: notices, problems: problems)
    }

    /// Skyve compares playset names ignoring case, and treats an empty name as none.
    static func sameName(_ first: String?, _ second: String?) -> Bool {
        switch (first.flatMap { $0.isEmpty ? nil : $0 }, second.flatMap { $0.isEmpty ? nil : $0 }) {
        case (nil, nil): true
        case let (first?, second?): first.caseInsensitiveCompare(second) == .orderedSame
        default: false
        }
    }

    // MARK: Files

    private static func skyveFolder(in roots: Roots) -> URL {
        roots.gameData.appending(path: "Skyve", directoryHint: .isDirectory)
    }

    /// The name in `CurrentPlayset`, or `nil` when the file is missing or empty.
    static func currentPlaysetName(in roots: Roots) -> String? {
        let file = skyveFolder(in: roots).appending(path: "CurrentPlayset")
        guard let data = FileManager.default.contents(atPath: file.path(percentEncoded: false)) else { return nil }
        // Skyve writes the bare name. Tolerate a byte-order mark or a trailing newline from a hand edit.
        var name = String(decoding: data, as: UTF8.self)
        if name.hasPrefix("\u{FEFF}") { name.removeFirst() }
        while let last = name.unicodeScalars.last, last == "\n" || last == "\r" { name.unicodeScalars.removeLast() }
        return name.isEmpty ? nil : name
    }

    /// The playset file with this name: an exact match first, then one that differs only in
    /// case, as Skyve compares names. A name is only compared, never turned into a path.
    static func playsetFile(named name: String, in roots: Roots) -> URL? {
        let files = playsetFiles(in: roots)
        return files.first { playsetName(of: $0) == name } ?? files.first { sameName(playsetName(of: $0), name) }
    }

    /// A playset's name: its file name without `.json`.
    static func playsetName(of file: URL) -> String {
        file.deletingPathExtension().lastPathComponent
    }

    /// Every playset file in `Profiles/`, sorted by file name.
    static func playsetFiles(in roots: Roots) -> [URL] {
        let folder = skyveFolder(in: roots).appending(path: "Profiles", directoryHint: .isDirectory)
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return contents
            .filter { $0.pathExtension.lowercased() == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func playset(at file: URL, currentName: String?) throws -> Playset {
        let bytes = try Data(contentsOf: file)
        let document = try NewtonsoftJSON(parsing: bytes)
        let name = Self.playsetName(of: file)
        let tokens = PathTokens(roots: roots)
        let gameTokens = PathTokens(roots.seenByGame)
        let fields = try PlaysetFields(document)

        return Playset(
            name: name,
            file: file,
            isCurrent: Self.sameName(name, currentName),
            isTemporary: fields.isTemporary,
            lastUsed: try fields.lastUsed ?? Self.modificationDate(of: file),
            lastEdited: try Self.modificationDate(of: file),
            created: (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast,
            mods: fields.mods.map {
                PlaysetMod(
                    relativePath: $0.relativePath,
                    localPath: tokens.localPath($0.relativePath),
                    workshopID: $0.workshopID,
                    isEnabled: $0.isEnabled,
                    package: library.package(at: gameTokens.localPath($0.relativePath))?.id
                )
            },
            assets: fields.assets.map {
                let installed = library.asset(at: gameTokens.localPath($0.relativePath))
                return PlaysetAsset(
                    relativePath: $0.relativePath,
                    localPath: tokens.localPath($0.relativePath),
                    workshopID: $0.workshopID,
                    package: installed?.package,
                    gamePath: installed?.asset.gamePath
                )
            },
            excludedDLCs: fields.excludedDLCs,
            launchOptions: fields.launchOptions,
            loadingScreenModSettings: fields.loadingScreenModSettings,
            roundTrip: Self.roundTrip(of: document, against: bytes),
            isFavorite: fields.isFavorite,
            color: fields.color,
            usage: fields.usage
        )
    }

    private static func modificationDate(of file: URL) throws -> Date {
        try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
    }

    private static func roundTrip(of document: NewtonsoftJSON, against original: Data) -> PlaysetRoundTrip {
        let written = document.indentedBytes
        if written.elementsEqual(original) { return .identical }
        let offset = zip(written, original).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            ?? min(written.count, original.count)
        return .differs(atByteOffset: offset)
    }
}

/// Skyve's relative-path tokens, replaced by the roots' paths with plain string replacement,
/// in Skyve's order. Nothing else in the path changes, so a doubled separator stays.
struct PathTokens {
    var localAppData: String
    var cities: String
    var workshop: String

    /// The tokens for the folders read here.
    init(roots: Roots) {
        localAppData = GamePaths.path(of: roots.gameData)
        cities = GamePaths.path(of: roots.gameInstall)
        workshop = GamePaths.path(of: roots.workshop)
    }

    /// The tokens as the game names the roots, to match entries against installed content.
    init(_ game: GamePaths) {
        localAppData = game.gameData
        cities = game.gameInstall
        workshop = game.workshop
    }

    func localPath(_ relativePath: String) -> String {
        relativePath
            .replacing("%LOCALAPPDATA%", with: localAppData)
            .replacing("%CITIES%", with: cities)
            .replacing("%WORKSHOP%", with: workshop)
    }
}
