import Foundation
import SkyveCore

public enum FixtureCaptureError: Error, Equatable {
    /// The output folder is a live folder or inside one. The capture only ever writes elsewhere.
    case outputInsideLiveFolder
    /// The output folder already holds files.
    case outputNotEmpty
}

/// A file the capture could not finish, and why.
public struct PendingStep: Sendable, Equatable {
    /// The file's path in the fixture layout.
    public var file: String
    public var reason: String
}

/// What one capture did.
public struct CaptureReport: Sendable {
    /// Files written, by their path in the fixture layout.
    public var copied: [String] = []
    /// Optional live files that did not exist.
    public var missing: [String] = []
    /// Files that should have been trimmed but held no entry the trim recognises, so they were
    /// copied whole. Review them before committing anything.
    public var untrimmed: [String] = []
    /// Files left out until a later step can produce them.
    public var pending: [PendingStep] = []
    /// `.enabled` keys in `userGameState.cgs` that match no mod folder, so they could not be
    /// recomputed and were left out.
    public var unmatchedEnabledKeys: [String] = []
    /// Personal data still found in the output. Review it before committing anything.
    public var leaks: [Leak] = []
}

/// What one capture copies.
public struct CaptureRequest: Sendable {
    /// The Workshop items to copy, and the entries the trimmed files keep.
    public var items: ItemSet
    /// Whether every file in a package (Workshop items, local mods and game mods) is replaced
    /// by ``FixtureCapture/placeholder``, keeping its name. Third-party content is never
    /// committed, so the fixtures are captured this way.
    public var placeholders: Bool
    /// The one CrossOver bottle whose Wine Skyve settings are copied, renamed to
    /// ``FixtureCapture/bottleName``. `nil` copies every bottle under its own name.
    public var bottle: String?
    /// A snapshot folder of the user's own Wine Skyve run, holding `GameData/` (the Skyve
    /// folder, `userGameState.cgs`, `LoadingScreenModRevisited.xml`) and
    /// `appworkshop_255710.acf`. When set, those files come from it instead of the live
    /// folders, its Skyve folder's `SubscriptionTransfer.xml`, Loading Screen Mod settings and
    /// Load Order Mod playsets (`LoadOrder/LOMPlaysets/` and its `Legacy/`) are copied too, and
    /// no bottle or Cupertino report is. Packages still come from the live
    /// folders. Snapshots are only read.
    public var snapshot: URL?

    public init(items: ItemSet, placeholders: Bool = false, bottle: String? = nil, snapshot: URL? = nil) {
        self.items = items
        self.placeholders = placeholders
        self.bottle = bottle
        self.snapshot = snapshot
    }

    /// Where the Game data files come from: the snapshot's `GameData/`, or the live folder.
    func gameData(live: Roots) -> URL {
        snapshot?.appending(path: "GameData", directoryHint: .isDirectory) ?? live.gameData
    }
}

/// Copies real files from the live folders into a new folder in the fixture layout, with the
/// home path rewritten to `/Users/fixture` and Steam ids replaced. The Workshop record and the
/// Skyve folder's files are trimmed to the item set by ``TrimmedFile``.
///
/// Live files are only read. The output is for review: copy what you need into
/// `SkyveCore/Fixtures/` by hand.
public struct FixtureCapture: Sendable {
    /// The live roots. They are only ever read.
    public var live: Roots
    /// The live home folder whose path is rewritten, such as `/Users/jane`.
    public var homePath: String

    public init(live: Roots, homePath: String) {
        self.live = live
        self.homePath = homePath
    }

    /// The username in ``homePath``.
    var username: String {
        URL(filePath: homePath, directoryHint: .isDirectory).lastPathComponent
    }

    /// What a package file holds in placeholder mode.
    public static let placeholder = Data("placeholder".utf8)

    /// The bottle name a chosen bottle is copied under.
    public static let bottleName = "Skyve"

    public func capture(into output: URL, request: CaptureRequest) throws -> CaptureReport {
        try checkOutput(output)

        var report = CaptureReport()
        for planned in try plannedCopies(request) {
            guard FileManager.default.fileExists(atPath: planned.source.path(percentEncoded: false)) else {
                report.missing.append(planned.destination)
                continue
            }
            let foundEntries = try copy(planned, request: request, into: output)
            report.copied.append(planned.destination)
            if !foundEntries {
                report.untrimmed.append(planned.destination)
            }
        }

        try captureGameState(into: output, from: request.gameData(live: live), workshopIDs: request.items.workshopIDs.sorted(), report: &report)

        if FileManager.default.fileExists(atPath: output.path(percentEncoded: false)) {
            report.leaks = try LeakScanner(currentUsername: username, knownSteamAccounts: liveSteamAccounts())
                .scan(folder: output)
        }
        return report
    }

    // MARK: Planning

    /// One live file to copy.
    private struct PlannedCopy {
        var source: URL
        /// The path in the fixture layout.
        var destination: String
        /// How the file is trimmed, if it is.
        var trim: TrimmedFile?
        /// Whether the file belongs to a package, so placeholder mode replaces it.
        var isPackageFile = false
    }

    /// Every live file to copy.
    private func plannedCopies(_ request: CaptureRequest) throws -> [PlannedCopy] {
        let gameData = request.gameData(live: live)
        let skyve = gameData.appending(path: "Skyve", directoryHint: .isDirectory)
        let snapshotFiles: [(String, TrimmedFile?)] = request.snapshot == nil ? [] : [("SubscriptionTransfer.xml", nil)]
        var copies: [PlannedCopy] = ([
            ("CurrentPlayset", nil), ("DlcConfig.xml", nil),
            ("ModConfig.xml", .modConfig), ("AssetConfig.xml", .assetConfig), ("AssetInfoCache.xml", .assetInfoCache),
            ("SubscriptionList.txt", .subscriptionList),
        ] + snapshotFiles).map { name, trim in
            PlannedCopy(source: skyve.appending(path: name), destination: "\(FixtureLayout.gameData)/Skyve/\(name)", trim: trim)
        }

        copies += try files(in: skyve.appending(path: "Profiles", directoryHint: .isDirectory))
            .filter { $0.pathExtension == "json" }
            .map { PlannedCopy(source: $0, destination: "\(FixtureLayout.gameData)/Skyve/Profiles/\($0.lastPathComponent)", trim: .playset) }

        copies.append(PlannedCopy(
            source: live.steam.appending(path: "steamapps/libraryfolders.vdf"),
            destination: "\(FixtureLayout.steam)/steamapps/libraryfolders.vdf"
        ))
        copies.append(PlannedCopy(
            source: request.snapshot?.appending(path: TrimmedFile.workshopRecord.rawValue) ?? live.steam.appending(path: Self.workshopRecordPath),
            destination: "\(FixtureLayout.steam)/\(Self.workshopRecordPath)",
            trim: .workshopRecord
        ))

        if request.snapshot == nil {
            copies.append(PlannedCopy(
                source: live.gameData.appending(path: Cupertino.reportPath),
                destination: "\(FixtureLayout.gameData)/\(Cupertino.reportPath)"
            ))
            copies += bottleFiles(bottle: request.bottle)
        } else {
            copies.append(PlannedCopy(
                source: gameData.appending(path: Self.loadingScreenModSettings),
                destination: "\(FixtureLayout.gameData)/\(Self.loadingScreenModSettings)"
            ))
            // Load Order Mod playsets, and the ones Skyve's conversion moved into `Legacy/`.
            for folder in [Self.loadOrderModPlaysets, "\(Self.loadOrderModPlaysets)/Legacy"] {
                copies += try files(in: gameData.appending(path: folder, directoryHint: .isDirectory))
                    .filter { $0.pathExtension.lowercased() == "xml" }
                    .map { PlannedCopy(source: $0, destination: "\(FixtureLayout.gameData)/\(folder)/\($0.lastPathComponent)") }
            }
        }

        for id in request.items.workshopIDs.sorted() {
            copies += try packageFiles(in: live.workshop.appending(path: id, directoryHint: .isDirectory), at: "\(FixtureLayout.workshop)/\(id)")
                .filter { !(id == Self.companionModID && $0.destination.hasPrefix("\(FixtureLayout.workshop)/\(id)/App/")) }
        }
        copies += try packageFiles(in: localModsFolder, at: "\(FixtureLayout.gameData)/Addons/Mods")
        copies += try packageFiles(in: gameModsFolder, at: "\(FixtureLayout.gameInstall)/Cities.app/Contents/Resources/Files/Mods")
        return copies
    }

    /// Loading Screen Mod's settings file in the **Game data folder**.
    static let loadingScreenModSettings = "LoadingScreenModRevisited.xml"

    /// The Load Order Mod's playsets in the **Game data folder**, which Skyve converts.
    static let loadOrderModPlaysets = "LoadOrder/LOMPlaysets"

    /// The **Workshop record**, below the Steam folder.
    static let workshopRecordPath = "steamapps/workshop/\(TrimmedFile.workshopRecord.rawValue)"

    /// The Workshop item of the **Companion mod**. Its `App/` folder is Skyve itself and is
    /// never copied.
    private static let companionModID = "2881031511"

    /// Every file below a package folder, or a folder of packages, except Finder's `.DS_Store`.
    private func packageFiles(in folder: URL, at destination: String) throws -> [PlannedCopy] {
        let base = folder.standardizedFileURL.path(percentEncoded: false)
        return try files(in: folder, recursive: true)
            .filter { $0.lastPathComponent != ".DS_Store" }
            .map { file in
                var relative = file.standardizedFileURL.path(percentEncoded: false).dropFirst(base.count)
                if relative.hasPrefix("/") { relative = relative.dropFirst() }
                return PlannedCopy(source: file, destination: "\(destination)/\(relative)", isPackageFile: true)
            }
    }

    /// Wine Skyve's files in each CrossOver bottle, or only in the chosen one: its
    /// `SessionSettings.json`, and its compatibility catalogue with the Steam caches the report
    /// reads. Nothing else in a bottle is copied.
    private func bottleFiles(bottle chosen: String?) -> [PlannedCopy] {
        guard let bottles = live.crossOverBottles else { return [] }
        let settings = WineSkyveSessions.settingsFiles(in: bottles).compactMap { settings -> PlannedCopy? in
            var settings = settings
            if let chosen {
                guard settings.bottle == chosen else { return nil }
                settings.bottle = Self.bottleName
            }
            return PlannedCopy(source: settings.file, destination: "\(FixtureLayout.crossOverBottles)/\(settings.relativePath)")
        }
        let compatibility = WineSkyveFolder.all(in: bottles).flatMap { folder -> [PlannedCopy] in
            if let chosen, folder.bottle != chosen { return [] }
            let bottle = chosen == nil ? folder.bottle : Self.bottleName
            return WineSkyveFolder.CompatibilityFile.allCases.map { file in
                PlannedCopy(
                    source: folder.url.appending(path: file.rawValue),
                    destination: "\(FixtureLayout.crossOverBottles)/\(bottle)/drive_c/users/\(folder.user)/\(WineSkyveFolder.pathInUserFolder)/\(file.rawValue)",
                    trim: TrimmedFile(rawValue: file.rawValue)
                )
            }
        }
        return settings + compatibility
    }

    /// The live 32-bit Steam account ids: each `subscribedby` in the Workshop record, and each
    /// Steam `userdata` folder. Numbers too short to be an account id are left out, so they
    /// can't flag every small number in the output.
    private func liveSteamAccounts() -> Set<String> {
        let record = (try? Data(contentsOf: live.steam.appending(path: Self.workshopRecordPath)))
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        let subscribers = record.matches(of: LeakScanner.subscriber).map { String($0.output.1) }
        let userdata = (try? FileManager.default.contentsOfDirectory(atPath: live.steam.appending(path: "userdata").path(percentEncoded: false))) ?? []
        return Set((subscribers + userdata).filter { $0.count >= Self.shortestSteamAccount && $0.allSatisfy(\.isNumber) })
    }

    /// The fewest digits a live Steam account id is taken to have.
    private static let shortestSteamAccount = 6

    private func files(in folder: URL, recursive: Bool = false) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return [] }
        let options: FileManager.DirectoryEnumerationOptions = recursive ? [] : [.skipsSubdirectoryDescendants]
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: options)
        var found: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                found.append(url)
            }
        }
        return found.sorted { $0.path() < $1.path() }
    }

    // MARK: Copying

    /// Copies one file. Returns `false` when it should have been trimmed but no entry was found.
    private func copy(_ planned: PlannedCopy, request: CaptureRequest, into output: URL) throws -> Bool {
        let destination = output.appending(path: planned.destination)
        var data = try Data(contentsOf: planned.source)
        var foundEntries = true
        if request.placeholders, planned.isPackageFile {
            data = Self.placeholder
        } else {
            if let trim = planned.trim {
                (data, foundEntries) = trim.trimmed(data, to: request.items)
                if [.compatibilityCatalogue, .steamModsCache].contains(trim) {
                    data = Self.withAuthorPlaceholders(data)
                }
            }
            if Self.isText(planned.source) {
                data = sanitised(data) ?? data
            }
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination)
        return foundEntries
    }

    private static let textExtensions: Set<String> = ["xml", "json", "txt", "vdf", "acf", "cfg", ""]

    private static func isText(_ url: URL) -> Bool {
        textExtensions.contains(url.pathExtension.lowercased())
    }

    /// Rewrites the home path to `/Users/fixture`, including Wine's `Z:\Users\<name>` forms,
    /// and replaces real Steam ids and the Workshop record's subscriber account ids. Returns
    /// `nil` for bytes that aren't valid UTF-8, which are then copied unchanged rather than
    /// corrupted.
    func sanitised(_ data: Data) -> Data? {
        String(validating: data, as: UTF8.self).map { Data(sanitised(text: $0).utf8) }
    }

    /// ``sanitised(_:)`` for text.
    func sanitised(text original: String) -> String {
        var text = original
        var home = homePath
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        text = text.replacing(home, with: FixtureLayout.home)

        let escaped = NSRegularExpression.escapedPattern(for: username)
        if let wineHome = try? Regex(#"([/\\]+users[/\\]+)"# + escaped + #"(?![\w.-])"#).ignoresCase() {
            text = text.replacing(wineHome) { match in
                (match.output[1].substring ?? "") + FixtureLayout.username
            }
        }
        text.replace(/(^|\D)7656119(?!0{7})\d{10}(?!\d)/) { $0.output.1 + FixtureLayout.steamID }
        text.replace(/("subscribedby"\s+")\d+"/) { $0.output.1 + FixtureLayout.steamAccount + "\"" }
        return text
    }

    /// Replaces each distinct Steam id with its own placeholder, in order of first appearance,
    /// so an author stays one author: the catalogue joins packages to `Authors` by Steam id.
    static func withAuthorPlaceholders(_ data: Data) -> Data {
        guard var text = String(validating: data, as: UTF8.self) else { return data }
        var placeholders: [Substring: String] = [:]
        text.replace(/(^|\D)(7656119(?!0{7})\d{10})(?!\d)/) { match in
            let id = match.output.2
            let placeholder = placeholders[id] ?? FixtureLayout.authorSteamID(placeholders.count + 1)
            placeholders[id] = placeholder
            return match.output.1 + placeholder
        }
        return Data(text.utf8)
    }

    // MARK: Safety

    private func checkOutput(_ output: URL) throws {
        if Self.isInsideLiveFolder(output, live: live) {
            throw FixtureCaptureError.outputInsideLiveFolder
        }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: output.path(percentEncoded: false))) ?? []
        if !contents.isEmpty {
            throw FixtureCaptureError.outputNotEmpty
        }
    }

    /// Whether `url` is one of the live folders or inside one, with symbolic links followed.
    /// Nothing is ever written there.
    static func isInsideLiveFolder(_ url: URL, live: Roots) -> Bool {
        let target = resolvedPath(url)
        return ([live.gameData, live.steam, live.workshop] + [live.crossOverBottles].compactMap(\.self)).contains { folder in
            let livePath = resolvedPath(folder)
            return target == livePath || target.hasPrefix(livePath + "/")
        }
    }

    /// The path with symlinks resolved and no trailing slash, also for a folder that doesn't
    /// exist yet.
    private static func resolvedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
