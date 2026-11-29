import Foundation

/// What a new **Playset** starts with.
public enum PlaysetStart: Sendable, Hashable {
    /// No mods, assets or DLC exclusions, every launch option off.
    case empty
    /// What the **Game-side files** load now: every **Included** **Mod** with its **Enabled**
    /// flag, every **Included** **Asset** and the DLCs `DlcConfig.xml` removes, as Skyve
    /// gathers a playset.
    case gameSideFiles
}

/// One change to a **Playset**. A change to what the playset already has changes nothing.
public enum PlaysetEdit: Sendable, Equatable {
    /// Includes the installed **Package**'s **Mod**, when the playset has no entry for it, with
    /// the **Enabled** flag the game has for it now, as Skyve adds a mod; or excludes it by
    /// removing every entry that resolves to the package.
    case setModIncluded(Package.ID, Bool)
    /// Sets the stored **Enabled** flag of the package's mod entries, including the mod when it
    /// has none.
    case setModEnabled(Package.ID, Bool)
    /// Includes or excludes the installed **Asset** with this game path (``Asset/gamePath``).
    case setAssetIncluded(gamePath: String, Bool)
    /// Removes every mod or asset entry stored with this path, compared ignoring case as Skyve
    /// does, such as an entry whose package isn't installed.
    case removeEntry(relativePath: String)
    /// Excludes a DLC by its app id, or stops excluding it.
    case setDLCExcluded(UInt32, Bool)
    case setLaunchOptions(LaunchOptions)
    /// Skyve's temporary flag. Skyve deletes a temporary playset when it next starts.
    case setTemporary(Bool)
    case setFavorite(Bool)
    case setColor(PlaysetColor?)
    case setUsage(PlaysetUsage)
    /// The Loading Screen Mod settings an **Apply** copies into `LoadingScreenModRevisited.xml`.
    case setLoadingScreenModSettings(LoadingScreenModSettings)
    /// Includes or excludes an installed **Package** as a whole: its **Mod**, as
    /// ``setModIncluded(_:_:)`` does, and every one of its **Assets**, as Skyve's include in
    /// another playset does. Excluding a **Required mod**'s package leaves its mod included.
    case setPackageIncluded(Package.ID, Bool)
    /// Skyve's Merge: includes every **Mod** and **Asset** another playset includes. Each of
    /// its mods, already included or not, takes the other playset's **Enabled** flag, except
    /// that a **Required mod** is never switched off. Entries whose packages aren't installed
    /// are copied too, so they stay listed as missing. Merging a playset into itself changes
    /// nothing.
    case mergeEntries(fromPlaysetNamed: String)
    /// Skyve's Exclude: excludes every **Mod** and **Asset** another playset includes, except
    /// the **Required mods**, and removes its entries whose packages aren't installed.
    /// Excluding a playset's items from itself changes nothing.
    case removeEntries(ofPlaysetNamed: String)
}

/// What ``Core/editPlayset(named:_:)`` did.
public struct PlaysetEditOutcome: Sendable, Equatable {
    /// The playset file's write: ``FileWrite/unchanged`` when the edits changed nothing, so the
    /// file wasn't touched.
    public var write: FileWrite
    /// The **Apply** of the edited **Current playset**, or `nil` when the playset isn't current,
    /// its file didn't change, or a **Pending apply** of another playset waits, which it leaves
    /// in place. A **Pending apply** while the game runs.
    public var apply: Result<ApplyOutcome, ApplyFailure>?
}

/// What ``Core/editEveryPlayset(_:)`` did.
public struct EveryPlaysetEditOutcome: Sendable, Equatable {
    /// The playsets whose files the edits changed, all saved in one write.
    public var changed: [String]
    /// The playset files that couldn't be read, which were left as they are.
    public var unreadable: [String]
    /// The **Apply** of the **Current playset** when it changed, as an edit applies it.
    public var apply: Result<ApplyOutcome, ApplyFailure>?
}

/// Why a playset operation changed nothing.
public enum PlaysetEditFailure: Error, Sendable, Equatable {
    /// The app is in **Read-only mode**, or a file couldn't be written.
    case write(WriteFailure)
    case noSuchPlayset(String)
    /// A playset file already has this name, compared ignoring case as Skyve and the disk do.
    case nameTaken(String)
    /// The name can't be a playset file's name.
    case invalidName(String)
    /// A **Pending apply** waits to apply this playset, so it can't be deleted, and no switch to
    /// the temporary playset can happen first.
    case hasPendingApply(String)
    /// A **Troubleshooting session** runs over this playset, and stopping it applies the
    /// playset again, so it can't be deleted or renamed, and no switch to the temporary
    /// playset can happen until the session ends.
    case inTroubleshootingSession(String)
    /// The playset file can't be read, so it can't be edited.
    case unreadable(String)
    /// No installed **Package** has this id, or it holds no **Mod** to include, or no
    /// installed **Asset** has the path.
    case noSuchPackage(Package.ID)
    case noSuchAsset(String)
    /// An exported playset file wasn't saved.
    case export(ExportFailure)

    public var message: String {
        switch self {
        case .write(let failure): failure.message
        case .noSuchPlayset(let name): "There is no playset named \(name)"
        case .nameTaken(let name): "A playset named \(name) already exists"
        case .invalidName(let name): name.trimmingCharacters(in: .whitespaces).isEmpty
            ? "A playset needs a name"
            : "\(name) can't be a playset name: it can't start with a dot or contain / or :"
        case .hasPendingApply(let name): "\(name) is waiting to be applied, so that has to happen first"
        case .inTroubleshootingSession(let name): "A troubleshooting session runs over \(name), so it has to end first"
        case .unreadable(let reason): "Couldn't read the playset: \(reason)"
        case .noSuchPackage(let id): "No installed mod is \(id)"
        case .noSuchAsset(let path): "No installed asset is at \(path)"
        case .export(let failure): failure.description
        }
    }
}

extension Core {
    /// The name Skyve gives a new playset: "New Playset", else "New Playset (1)", and so on.
    public func suggestedPlaysetName() async -> String {
        let taken = Set(PlaysetsReader.playsetFiles(in: roots).map { PlaysetsReader.playsetName(of: $0).lowercased() })
        var name = "New Playset"
        var counter = 1
        while taken.contains(name.lowercased()) {
            name = "New Playset (\(counter))"
            counter += 1
        }
        return name
    }

    /// Creates a playset file named `name`, with `LastUsed` set to `now` in `timeZone`'s offset
    /// as Skyve does. It isn't made current.
    public func createPlayset(named name: String, from start: PlaysetStart, now: Date = .now, timeZone: TimeZone = .current) async throws(PlaysetEditFailure) {
        try await refuseInReadOnlyMode()
        try await serially { () async throws(PlaysetEditFailure) in
            let file = try newPlaysetFile(named: name)
            let lastUsed = PlaysetDocument.dotNetLocalTime(now, in: timeZone)
            let document = switch start {
            case .empty: PlaysetDocument.new(name: name, lastUsed: lastUsed)
            case .gameSideFiles: gameSideSnapshot(named: name, lastUsed: lastUsed)
            }
            try await writeNewPlayset(document.bytes, to: file)
        }
    }

    /// Copies a playset with everything in it, unknown fields too, to a new file named `newName`.
    public func duplicatePlayset(named name: String, as newName: String) async throws(PlaysetEditFailure) {
        try await refuseInReadOnlyMode()
        try await serially { () async throws(PlaysetEditFailure) in
            var document = try readPlayset(at: try existingPlaysetFile(named: name))
            let file = try newPlaysetFile(named: newName)
            document.setName(newName)
            try await writeNewPlayset(document.bytes, to: file)
        }
    }

    /// `name` as Skyve's rename makes it a file name: `\ / : ? < > |` removed, `"` turned into
    /// `'` and `*` into a space.
    public static func escapedPlaysetName(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars where !#"\/:?<>|"#.unicodeScalars.contains(scalar) {
            scalars.append(scalar == "\"" ? "'" : scalar == "*" ? " " : scalar)
        }
        return String(scalars)
    }

    /// Renames a playset by moving its file, as Skyve does, so its bytes don't change. The new
    /// name loses the characters a file name can't hold, as Skyve's rename strips them
    /// (``escapedPlaysetName(_:)``), and the name the playset got is returned. Renaming
    /// the **Current playset** rewrites `CurrentPlayset` to keep it current, and a **Pending
    /// apply** of it follows the new name. The rename and the `CurrentPlayset` rewrite happen
    /// together, after one look at the process table, so neither is left half done.
    @discardableResult
    public func renamePlayset(named name: String, to typedName: String) async throws(PlaysetEditFailure) -> String {
        try await refuseInReadOnlyMode()
        let newName = Self.escapedPlaysetName(typedName)
        return try await serially { () async throws(PlaysetEditFailure) -> String in
            let file = try existingPlaysetFile(named: name)
            // As Skyve's rename, the same name changes nothing.
            if PlaysetsReader.playsetName(of: file) == newName { return newName }
            if let session = troubleshootingSession(), PlaysetsReader.sameName(session.playsetName, PlaysetsReader.playsetName(of: file)) {
                throw .inTroubleshootingSession(PlaysetsReader.playsetName(of: file))
            }
            let destination = try newPlaysetFile(named: newName)
            let oldName = PlaysetsReader.playsetName(of: file)
            let keepsCurrent = isCurrentPlayset(oldName).then {
                PlannedWrite(file: currentPlaysetFile, write: rewriting(currentPlaysetFile, with: Data(newName.utf8)))
            }
            // The Pending apply moves first, from app storage, which is always writable, and
            // moves back when the rename fails.
            let pending = pendingApply(of: oldName)
            try movePendingApply(pending, to: newName)
            do throws(PlaysetEditFailure) {
                try await gated { () async throws(WriteFailure) in
                    try await writeGate.move(file, to: destination, alongside: keepsCurrent, probe: processProbe, whileGameRuns: true)
                }
            } catch {
                try? movePendingApply(pending, to: oldName)
                throw error
            }
            return newName
        }
    }

    /// Moves a playset file to `trash` and returns where it went. Deleting the **Current
    /// playset** moves `CurrentPlayset` to the Trash first, in the same gate call, so the
    /// temporary playset takes over, as Skyve's delete falls back to it. A playset a **Pending
    /// apply** waits to apply is refused. The app passes ``SystemTrash``.
    @discardableResult
    public func deletePlayset(named name: String, trash: some Trash) async throws(PlaysetEditFailure) -> URL {
        try await refuseInReadOnlyMode()
        return try await serially { () async throws(PlaysetEditFailure) -> URL in
            let file = try existingPlaysetFile(named: name)
            let fileName = PlaysetsReader.playsetName(of: file)
            if pendingApply(of: fileName) != nil { throw .hasPendingApply(fileName) }
            if let session = troubleshootingSession(), PlaysetsReader.sameName(session.playsetName, fileName) {
                throw .inTroubleshootingSession(fileName)
            }
            // CurrentPlayset goes first: should Skyve.exe start between the two, no playset is
            // current, and the playset is still there.
            let current = isCurrentPlayset(fileName) ? [PlannedTrash(item: currentPlaysetFile, allowedIn: roots.skyveFolder)] : []
            return try await gated { () async throws(WriteFailure) in
                let moves = try await writeGate.moveToTrash(current + [PlannedTrash(item: file, allowedIn: playsetFolder)], trash: trash, probe: processProbe, whileGameRuns: true)
                if let failed = moves.failed.first { throw .failed(path: failed.item.path(percentEncoded: false), reason: failed.reason) }
                guard let moved = moves.moved.first(where: { $0.original == file }) else { throw .failed(path: file.path(percentEncoded: false), reason: "it is no longer there") }
                return moved.inTrash
            }
        }
    }

    /// Switches to Skyve's temporary playset, which isn't a file: no playset is current, and the
    /// **Game-side files** stay as they are. Skyve deletes `CurrentPlayset` for this; the app
    /// moves it to `trash`. Refused while a **Pending apply** waits to make a playset current.
    /// The app passes ``SystemTrash``.
    public func useTemporaryPlayset(trash: some Trash) async throws(PlaysetEditFailure) {
        try await refuseInReadOnlyMode()
        try await serially { () async throws(PlaysetEditFailure) in
            if let pending = PendingApplyStore(storage: roots.appStorage).read() { throw .hasPendingApply(pending.playsetName) }
            if let session = troubleshootingSession() { throw .inTroubleshootingSession(session.playsetName) }
            guard FileManager.default.fileExists(atPath: currentPlaysetFile.path(percentEncoded: false)) else { return }
            try await gated { () async throws(WriteFailure) in
                let moves = try await writeGate.moveToTrash([PlannedTrash(item: currentPlaysetFile, allowedIn: roots.skyveFolder)], trash: trash, probe: processProbe, whileGameRuns: true)
                if let failed = moves.failed.first { throw .failed(path: failed.item.path(percentEncoded: false), reason: failed.reason) }
            }
        }
    }

    private var currentPlaysetFile: URL {
        roots.skyveFolder.appending(path: "CurrentPlayset")
    }

    /// Makes `edits` to a playset and saves it, unless they change nothing. Then, when it is the
    /// **Current playset**, applies it: right away, or as a **Pending apply** while the game or
    /// Skyve.exe runs. The playset file is saved even while the game runs.
    public func editPlayset(named name: String, _ edits: [PlaysetEdit]) async throws(PlaysetEditFailure) -> PlaysetEditOutcome {
        try await refuseInReadOnlyMode()
        let (write, fileName) = try await serially { () async throws(PlaysetEditFailure) -> (FileWrite, String) in
            let file = try existingPlaysetFile(named: name)
            let original = try readPlayset(at: file)
            var document = original
            let library = LibraryScan(roots: roots).library().joined(with: GameSideFiles(gameData: roots.gameData))
            let index = LibraryIndex(library)
            for edit in edits {
                try apply(edit, to: &document, in: file, library: library, index: index)
            }
            let write: FileWrite = document == original
                ? .unchanged
                : rewriting(file, with: document.bytes)
            try await self.write(write, to: file)
            return (write, PlaysetsReader.playsetName(of: file))
        }
        guard write != .unchanged, isCurrentPlayset(fileName) else {
            return PlaysetEditOutcome(write: write, apply: nil)
        }
        return PlaysetEditOutcome(write: write, apply: await applyAfterEdit(of: fileName))
    }

    /// The **Apply** of the edited **Current playset** `name`, or `nil` when a **Pending apply**
    /// of another playset waits: that one will become current, so it is kept and this edit
    /// isn't applied. `apply` takes the one-at-a-time turn itself, so this runs after the
    /// edit's turn ends.
    private func applyAfterEdit(of name: String) async -> Result<ApplyOutcome, ApplyFailure>? {
        let otherPending = PendingApplyStore(storage: roots.appStorage).read().map { !PlaysetsReader.sameName($0.playsetName, name) } ?? false
        if otherPending { return nil }
        return await Result { () async throws(ApplyFailure) in try await apply(playsetNamed: name, leavingOut: []) }
    }

    /// Makes `edits` to every readable playset, such as including a package in all of them, as
    /// Skyve's "in all playsets" does. Every changed file is saved in one write through the
    /// gate, so Skyve.exe starting part way leaves all of them as they were. Then the **Current
    /// playset**, if it changed, is applied as ``editPlayset(named:_:)`` applies it.
    public func editEveryPlayset(_ edits: [PlaysetEdit]) async throws(PlaysetEditFailure) -> EveryPlaysetEditOutcome {
        try await refuseInReadOnlyMode()
        var outcome = try await serially { () async throws(PlaysetEditFailure) -> EveryPlaysetEditOutcome in
            let library = LibraryScan(roots: roots).library().joined(with: GameSideFiles(gameData: roots.gameData))
            let index = LibraryIndex(library)
            var writes: [PlannedWrite] = []
            var outcome = EveryPlaysetEditOutcome(changed: [], unreadable: [], apply: nil)
            for file in PlaysetsReader.playsetFiles(in: roots) {
                guard let original = try? readPlayset(at: file) else {
                    outcome.unreadable.append(PlaysetsReader.playsetName(of: file))
                    continue
                }
                var document = original
                for edit in edits {
                    try apply(edit, to: &document, in: file, library: library, index: index)
                }
                guard document != original else { continue }
                writes.append(PlannedWrite(file: file, write: rewriting(file, with: document.bytes)))
                outcome.changed.append(PlaysetsReader.playsetName(of: file))
            }
            if !writes.isEmpty {
                try await gated { () async throws(WriteFailure) in
                    try await writeGate.write(writes, probe: processProbe, whileGameRuns: true)
                }
            }
            return outcome
        }
        if let current = outcome.changed.first(where: isCurrentPlayset) {
            outcome.apply = await applyAfterEdit(of: current)
        }
        return outcome
    }

    /// The save of a playset with `LastUsed` set to `now`, which an **Apply** adds to its
    /// write, or `nil` when the file can't be read.
    func lastUsedWrite(ofPlaysetNamed name: String, at now: Date, in timeZone: TimeZone) -> PlannedWrite? {
        guard let file = PlaysetsReader.playsetFile(named: name, in: roots),
            let existing = FileManager.default.contents(atPath: file.path(percentEncoded: false)),
            let json = try? NewtonsoftJSON(parsing: existing)
        else { return nil }
        var document = PlaysetDocument(json: json)
        document.setLastUsed(PlaysetDocument.dotNetLocalTime(now, in: timeZone))
        return PlannedWrite(file: file, write: FileWrite(existing: existing, new: document.bytes))
    }

    // MARK: Steps

    /// Refuses before anything is looked up, so the reason is the gate's whatever the names.
    func refuseInReadOnlyMode() async throws(PlaysetEditFailure) {
        if let reason = writeGate.readOnlyReason(while: await processProbe.runningProcesses()) {
            throw .write(.refused(reason))
        }
    }

    /// Runs one read-compute-write at a time, so it never mixes with an **Apply**.
    func serially<Value: Sendable>(_ body: @Sendable () async throws(PlaysetEditFailure) -> Value) async throws(PlaysetEditFailure) -> Value {
        try await writeGate.serialWrites.run { await Result { () async throws(PlaysetEditFailure) in try await body() } }.get()
    }

    /// Runs one gate call, its refusal or failure becoming ``PlaysetEditFailure/write(_:)``.
    func gated<Value>(_ body: () async throws(WriteFailure) -> Value) async throws(PlaysetEditFailure) -> Value {
        do {
            return try await body()
        } catch {
            throw .write(error)
        }
    }

    /// Writes one file of the **Skyve folder** through the gate. The game may run meanwhile.
    private func write(_ write: FileWrite, to file: URL) async throws(PlaysetEditFailure) {
        try await gated { () async throws(WriteFailure) in
            try await writeGate.write([PlannedWrite(file: file, write: write)], probe: processProbe, whileGameRuns: true)
        }
    }

    private func isCurrentPlayset(_ name: String) -> Bool {
        PlaysetsReader.sameName(name, PlaysetsReader.currentPlaysetName(in: roots))
    }

    /// What writing `bytes` over `file` as it is on disk now would do.
    private func rewriting(_ file: URL, with bytes: Data) -> FileWrite {
        FileWrite(existing: FileManager.default.contents(atPath: file.path(percentEncoded: false)), new: bytes)
    }

    /// The **Pending apply** of the playset with this name, if one is recorded.
    private func pendingApply(of name: String) -> PendingApply? {
        PendingApplyStore(storage: roots.appStorage).read().flatMap { PlaysetsReader.sameName($0.playsetName, name) ? $0 : nil }
    }

    /// Records `pending`, when there is one, under the playset name `name`.
    private func movePendingApply(_ pending: PendingApply?, to name: String) throws(PlaysetEditFailure) {
        guard var pending else { return }
        pending.playsetName = name
        do {
            try PendingApplyStore(storage: roots.appStorage).record(pending, gate: writeGate)
        } catch {
            throw .write(.failed(path: PendingApplyStore.relativePath, reason: error.localizedDescription))
        }
        writeGate.pendingApplyRecordChanges.notify()
    }

    private var playsetFolder: URL {
        roots.skyveFolder.appending(path: "Profiles", directoryHint: .isDirectory)
    }

    func existingPlaysetFile(named name: String) throws(PlaysetEditFailure) -> URL {
        guard let file = PlaysetsReader.playsetFile(named: name, in: roots) else { throw .noSuchPlayset(name) }
        return file
    }

    /// The file for a new playset named `name`, refused when the name is invalid or any playset
    /// file, readable or not, already has it.
    func newPlaysetFile(named name: String) throws(PlaysetEditFailure) -> URL {
        let isBlank = name.trimmingCharacters(in: .whitespaces).isEmpty
        let hasControl = name.unicodeScalars.contains { $0.properties.generalCategory == .control }
        guard !isBlank, !hasControl, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              "\(name).json".utf8.count <= 255 else {
            throw .invalidName(name)
        }
        if PlaysetsReader.playsetFiles(in: roots).contains(where: { PlaysetsReader.sameName(PlaysetsReader.playsetName(of: $0), name) }) {
            throw .nameTaken(name)
        }
        return playsetFolder.appending(path: "\(name).json")
    }

    private func readPlayset(at file: URL) throws(PlaysetEditFailure) -> PlaysetDocument {
        do {
            let document = try NewtonsoftJSON(parsing: try Data(contentsOf: file))
            _ = try PlaysetFields(document)
            return PlaysetDocument(json: document)
        } catch {
            throw .unreadable("\(error)")
        }
    }

    func writeNewPlayset(_ bytes: Data, to file: URL) async throws(PlaysetEditFailure) {
        try await createPlaysetFolderIfNeeded()
        try await write(FileWrite(existing: nil, new: bytes), to: file)
    }

    /// Creates `Profiles/` through the gate when it isn't there yet.
    func createPlaysetFolderIfNeeded() async throws(PlaysetEditFailure) {
        if !FileManager.default.fileExists(atPath: playsetFolder.path(percentEncoded: false)) {
            try await gated { () async throws(WriteFailure) in try await writeGate.createFolder(playsetFolder, probe: processProbe, whileGameRuns: true) }
        }
    }

    /// A new playset of what the **Game-side files** load now, as Skyve gathers one: entries
    /// in Skyve's order of their stored paths.
    func gameSideSnapshot(named name: String, lastUsed: String) -> PlaysetDocument {
        let files = GameSideFiles(gameData: roots.gameData)
        let library = LibraryScan(roots: roots).library().joined(with: files)
        let tokens = PathTokens(roots.seenByGame)
        let mods = library.packages
            .filter { $0.mod != nil && $0.modState?.isIncluded == true }
            .map { (path: tokens.relativePath($0.gamePath), workshopID: $0.id.workshopID?.rawValue, enabled: $0.modState?.enabled == .enabled) }
            .sorted { GamePathComparison.skyveOrder($0.path, $1.path) }
            .map { PlaysetDocument.modEntry(relativePath: $0.path, workshopID: $0.workshopID, isEnabled: $0.enabled) }
        let assets = library.packages
            .flatMap { package in package.assets.filter(\.isIncluded).map { (path: tokens.relativePath($0.gamePath), workshopID: package.id.workshopID?.rawValue) } }
            .sorted { GamePathComparison.skyveOrder($0.path, $1.path) }
            .map { PlaysetDocument.assetEntry(relativePath: $0.path, workshopID: $0.workshopID) }
        return .new(name: name, lastUsed: lastUsed, mods: mods, assets: assets, excludedDLCs: files.removedDLCs)
    }

    /// Makes one edit to `document`, the playset in `target`.
    private func apply(_ edit: PlaysetEdit, to document: inout PlaysetDocument, in target: URL, library: Library, index: LibraryIndex) throws(PlaysetEditFailure) {
        let tokens = PathTokens(roots.seenByGame)
        func entryGamePath(_ entry: NewtonsoftJSON) -> String {
            tokens.localPath(entry["RelativePath"]?.string ?? "")
        }
        func package(of entry: NewtonsoftJSON) -> Package.ID? {
            index.package(at: entryGamePath(entry))?.id
        }
        /// A mod entry's identity: its installed package, else its stored path ignoring case.
        func modKey(_ entry: NewtonsoftJSON) -> String? {
            if let id = package(of: entry) { return "package \(id)" }
            return entry["RelativePath"]?.string.map { "path \($0.lowercased())" }
        }
        /// An asset entry's identity: its installed asset's file, else its stored path ignoring case.
        func assetKey(_ entry: NewtonsoftJSON) -> String? {
            if let installed = index.asset(at: entryGamePath(entry)) { return "asset \(installed.asset.path)" }
            return entry["RelativePath"]?.string.map { "path \($0.lowercased())" }
        }
        /// Another playset's file, or `nil` when it is this one, which a merge or exclude leaves as it is.
        func otherPlayset(_ other: String) throws(PlaysetEditFailure) -> PlaysetDocument? {
            let file = try existingPlaysetFile(named: other)
            if file.standardizedFileURL == target.standardizedFileURL { return nil }
            return try readPlayset(at: file)
        }
        func newModEntry(_ id: Package.ID, enabled: Bool) throws(PlaysetEditFailure) -> NewtonsoftJSON {
            guard let installed = library.package(id), installed.mod != nil else { throw .noSuchPackage(id) }
            return PlaysetDocument.modEntry(relativePath: tokens.relativePath(installed.gamePath), workshopID: installed.id.workshopID?.rawValue, isEnabled: enabled)
        }

        switch edit {
        case .setModIncluded(let id, let included):
            var mods = document.entries(.mods)
            let isIncluded = mods.contains { package(of: $0) == id }
            if included, !isIncluded {
                mods = PlaysetDocument.inserting(try newModEntry(id, enabled: library.package(id)?.modState?.enabled == .enabled), into: mods)
            } else if !included {
                mods.removeAll { package(of: $0) == id }
            }
            document.setEntries(.mods, mods)
        case .setModEnabled(let id, let enabled):
            var mods = document.entries(.mods)
            if mods.contains(where: { package(of: $0) == id }) {
                mods = mods.map { package(of: $0) == id ? PlaysetDocument.settingEnabled($0, to: enabled) : $0 }
            } else {
                mods = PlaysetDocument.inserting(try newModEntry(id, enabled: enabled), into: mods)
            }
            document.setEntries(.mods, mods)
        case .setAssetIncluded(let gamePath, let included):
            guard let target = index.asset(at: gamePath) else { throw .noSuchAsset(gamePath) }
            func isTarget(_ entry: NewtonsoftJSON) -> Bool {
                index.asset(at: entryGamePath(entry))?.asset.path == target.asset.path
            }
            var assets = document.entries(.assets)
            if included, !assets.contains(where: isTarget) {
                assets = PlaysetDocument.inserting(PlaysetDocument.assetEntry(relativePath: tokens.relativePath(target.asset.gamePath), workshopID: target.package.workshopID?.rawValue), into: assets)
            } else if !included {
                assets.removeAll(where: isTarget)
            }
            document.setEntries(.assets, assets)
        case .setPackageIncluded(let id, let included):
            guard let installed = library.package(id) else { throw .noSuchPackage(id) }
            if installed.mod != nil, included || !installed.isRequired {
                try apply(.setModIncluded(id, included), to: &document, in: target, library: library, index: index)
            }
            for asset in installed.assets {
                try apply(.setAssetIncluded(gamePath: asset.gamePath, included), to: &document, in: target, library: library, index: index)
            }
        case .mergeEntries(let other):
            guard let source = try otherPlayset(other) else { break }
            // The other playset's flag per installed package, any entry enabling it, as Skyve
            // sets each in turn and never turns a Required mod off.
            var flags: [Package.ID: Bool] = [:]
            for entry in source.entries(.mods) {
                guard let id = package(of: entry) else { continue }
                let enabled = flags[id] ?? (library.package(id)?.isRequired == true)
                flags[id] = enabled || entry["Enabled"]?.bool == true
            }
            var mods = document.entries(.mods).map { entry in
                package(of: entry).flatMap { flags[$0] }.map { PlaysetDocument.settingEnabled(entry, to: $0) } ?? entry
            }
            var present = Set(mods.compactMap(modKey))
            for entry in source.entries(.mods) {
                guard let key = modKey(entry), !present.contains(key) else { continue }
                let enabled = package(of: entry).flatMap { flags[$0] }
                mods = PlaysetDocument.inserting(enabled.map { PlaysetDocument.settingEnabled(entry, to: $0) } ?? entry, into: mods)
                present.insert(key)
            }
            document.setEntries(.mods, mods)
            var assets = document.entries(.assets)
            var presentAssets = Set(assets.compactMap(assetKey))
            for entry in source.entries(.assets) {
                guard let key = assetKey(entry), !presentAssets.contains(key) else { continue }
                assets = PlaysetDocument.inserting(entry, into: assets)
                presentAssets.insert(key)
            }
            document.setEntries(.assets, assets)
        case .removeEntries(let other):
            guard let source = try otherPlayset(other) else { break }
            let removedMods = Set(source.entries(.mods).filter { entry in
                package(of: entry).flatMap(library.package)?.isRequired != true
            }.compactMap(modKey))
            document.setEntries(.mods, document.entries(.mods).filter { modKey($0).map { !removedMods.contains($0) } ?? true })
            let removedAssets = Set(source.entries(.assets).compactMap(assetKey))
            document.setEntries(.assets, document.entries(.assets).filter { assetKey($0).map { !removedAssets.contains($0) } ?? true })
        case .removeEntry(let relativePath):
            for list in [PlaysetDocument.EntryList.mods, .assets] {
                document.setEntries(list, document.entries(list).filter {
                    $0["RelativePath"]?.string?.caseInsensitiveCompare(relativePath) != .orderedSame
                })
            }
        case .setDLCExcluded(let id, let excluded): document.setDLC(id, excluded: excluded)
        case .setLaunchOptions(let options): document.setLaunchOptions(options)
        case .setTemporary(let temporary): document.setBool("Temporary", to: temporary)
        case .setFavorite(let favorite): document.setBool("IsFavorite", to: favorite)
        case .setColor(let color): document.setColor(color)
        case .setUsage(let usage): document.setUsage(usage)
        case .setLoadingScreenModSettings(let settings): document.setLoadingScreenModSettings(settings)
        }
    }
}

extension PathTokens {
    /// A path with the roots' paths replaced by Skyve's tokens, by plain replacement in Skyve's
    /// order: `%LOCALAPPDATA%`, then `%CITIES%`, then `%WORKSHOP%`.
    func relativePath(_ localPath: String) -> String {
        localPath
            .replacing(localAppData, with: "%LOCALAPPDATA%")
            .replacing(cities, with: "%CITIES%")
            .replacing(workshop, with: "%WORKSHOP%")
    }
}

private extension Bool {
    /// The value when `true`, else `nil`.
    func then<Value>(_ value: () -> Value) -> Value? {
        self ? value() : nil
    }
}
