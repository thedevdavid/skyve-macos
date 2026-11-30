import Darwin
import Foundation

/// The single gate every write to disk goes through.
///
/// It writes the game's and Skyve's files only under the ``WritePolicy/allowing`` policy, and
/// never while Skyve.exe runs: before every write, and again right before the files are
/// replaced, it asks the process probe and the policy afresh (the **Single writer** rule). In
/// the app the policy follows the **Read-only mode** setting. The app's own storage folder is
/// the one place it lets the core write whatever the policy.
struct WriteGate: Sendable {
    /// The policy now, shared by every copy of one core.
    let policySwitch: WritePolicySwitch
    /// Tells ``Core/pendingApplyUpdates()`` that ``Core/apply(playsetNamed:now:timeZone:)`` recorded or
    /// cleared the **Pending apply**. Every copy of one core shares it.
    let pendingApplyRecordChanges = PendingApplyRecordChanges()
    /// The one coexistence pipeline every ``Core/coexistenceUpdates()`` stream shares, so the
    /// app watches the Skyve folder and the processes once. Every copy of one core shares it.
    let coexistenceBroadcast = CoexistenceBroadcast()
    /// Runs one batch of writes at a time within this process, so two applies never mix.
    let serialWrites = SerialWrites()
    /// Whether a **Mod** is **Enabled** exactly when **Included** (Skyve's simple mode), which
    /// every **Apply** follows. Every copy of one core shares it.
    let enabledFollowsIncluded = EnabledFollowsIncludedSwitch()

    init(policy: WritePolicy = .refusing) {
        policySwitch = WritePolicySwitch(policy)
    }

    var policy: WritePolicy { policySwitch.current }

    /// Why writes are refused while `processes` are running, or `nil` when they are allowed.
    func readOnlyReason(while processes: RunningProcesses) -> ReadOnlyReason? {
        if processes.isSkyveRunning { return .skyveRunning }
        return policy == .refusing ? .readOnlyModeOn : nil
    }

    /// Whether the policy lets the core write the game's and Skyve's files at all.
    var allowsWrites: Bool { policy != .refusing }

    /// Asks to write, reading the process table again first.
    /// With `whileGameRuns` false, a running game refuses too.
    func authorizeWrite(probe: any ProcessProbe, whileGameRuns: Bool) async throws(WriteFailure) {
        let processes = await probe.runningProcesses()
        if let reason = readOnlyReason(while: processes) { throw .refused(reason) }
        if !whileGameRuns, processes.isGameRunning { throw .gameRunning }
    }

    /// Writes every ``FileWrite/rewritten(_:)`` file atomically, asking `probe` whether
    /// Skyve.exe runs, and with `whileGameRuns` false whether the game runs, before staging
    /// and again before replacing, and leaves every
    /// ``FileWrite/unchanged`` one untouched, keeping its modification date.
    ///
    /// Each new file is first written to a temporary file in its own folder. Only once all of
    /// them are staged, and the probe still shows no Skyve.exe, is each renamed over its
    /// original. A failure while staging removes the temporary files and leaves every original
    /// intact; a failed rename leaves the files renamed before it replaced. A file that is a
    /// symbolic link is written at the link's target, so the link stays.
    func write(_ writes: [PlannedWrite], probe: any ProcessProbe, whileGameRuns: Bool) async throws(WriteFailure) {
        try await authorizeWrite(probe: probe, whileGameRuns: whileGameRuns)
        let changed = writes.compactMap { planned -> (file: URL, data: Data)? in
            guard case .rewritten(let data) = planned.write else { return nil }
            return (planned.file.resolvingSymlinksInPath(), data)
        }
        guard !changed.isEmpty else { return }

        var staged: [(temporary: URL, file: URL)] = []
        func discardStaged() {
            for item in staged { try? FileManager.default.removeItem(at: item.temporary) }
        }
        for (file, data) in changed {
            let temporary = file.deletingLastPathComponent()
                .appending(path: ".\(file.lastPathComponent).skyve-macos-\(UUID().uuidString)")
            do {
                try data.write(to: temporary, options: .withoutOverwriting)
                staged.append((temporary, file))
                try Self.copyPermissions(from: file, to: temporary)
            } catch {
                discardStaged()
                throw .failed(path: Self.path(file), reason: error.localizedDescription)
            }
        }

        do {
            try await authorizeWrite(probe: probe, whileGameRuns: whileGameRuns)
        } catch {
            discardStaged()
            throw error
        }
        for (index, item) in staged.enumerated() where rename(Self.path(item.temporary), Self.path(item.file)) != 0 {
            let reason = String(cString: strerror(errno))
            staged = Array(staged[index...])
            discardStaged()
            throw .failed(path: Self.path(item.file), reason: reason)
        }
    }

    /// Asks to write `file` in the app's own storage folder, `storage`. Allowed only below it.
    func authorizeAppStorageWrite(to file: URL, in storage: URL?) throws(OutsideAppStorage) {
        guard let storage else { throw OutsideAppStorage(file: file) }
        let folder = Self.resolved(storage)
        let path = Self.resolved(file)
        guard path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") else { throw OutsideAppStorage(file: file) }
    }

    /// The path with symbolic links followed in its deepest part that exists, so a folder and a
    /// file not yet written below it compare alike, such as under `/tmp` and `/private/tmp`.
    private static func resolved(_ url: URL) -> String {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return rest.reduce(existing.resolvingSymlinksInPath()) { $0.appending(path: $1) }.path(percentEncoded: false)
    }

    /// Writes `data` to `file` in the app's own storage folder, `storage`, after
    /// ``authorizeAppStorageWrite(to:in:)``, making its folder first and replacing the file
    /// atomically.
    func writeToAppStorage(_ data: Data, at file: URL, in storage: URL?) throws {
        try authorizeAppStorageWrite(to: file, in: storage)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    /// Replaces `folder` in the app's own storage folder, `storage`, with one holding exactly
    /// `files` (file names and their bytes), after ``authorizeAppStorageWrite(to:in:)``. The new
    /// folder is staged beside it and swapped in whole, so the old one stays until the new one
    /// is complete; a failure removes the staged folder and leaves the old one.
    func replaceAppStorageFolder(_ files: [String: Data], at folder: URL, in storage: URL?) throws {
        let staging = folder.deletingLastPathComponent()
            .appending(path: ".\(folder.lastPathComponent)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try authorizeAppStorageWrite(to: folder, in: storage)
        try authorizeAppStorageWrite(to: staging, in: storage)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            for (name, data) in files {
                try data.write(to: staging.appending(path: name))
            }
            if FileManager.default.fileExists(atPath: Self.path(folder)) {
                _ = try FileManager.default.replaceItemAt(folder, withItemAt: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: folder)
            }
        } catch {
            try? removeFromAppStorage(staging, in: storage)
            throw error
        }
    }

    /// Writes `value` as JSON to `file` in the app's own storage folder, as
    /// ``writeToAppStorage(_:at:in:)`` does, pretty-printed with sorted keys unless the store
    /// asks otherwise.
    func writeJSONToAppStorage(
        _ value: some Encodable,
        at file: URL,
        in storage: URL?,
        outputFormatting: JSONEncoder.OutputFormatting = [.prettyPrinted, .sortedKeys],
        dateEncodingStrategy: JSONEncoder.DateEncodingStrategy = .deferredToDate
    ) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = outputFormatting
        encoder.dateEncodingStrategy = dateEncodingStrategy
        try writeToAppStorage(encoder.encode(value), at: file, in: storage)
    }

    /// A replaced file keeps its original's permissions.
    private static func copyPermissions(from original: URL, to temporary: URL) throws {
        guard let permissions = try? FileManager.default.attributesOfItem(atPath: path(original))[.posixPermissions] else { return }
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: path(temporary))
    }

    private static func path(_ url: URL) -> String {
        url.path(percentEncoded: false)
    }
}

/// A write the ``WriteGate`` refused because it is not in the app's own storage folder, or
/// there is none.
struct OutsideAppStorage: Error, Equatable {
    var file: URL
}

/// One batch of writes at a time: ``run(_:)`` waits for the batch before it to finish.
actor SerialWrites {
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<Value: Sendable>(_ body: @Sendable () async -> Value) async -> Value {
        if isBusy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isBusy = true
        }
        let value = await body()
        if waiting.isEmpty {
            isBusy = false
        } else {
            waiting.removeFirst().resume()
        }
        return value
    }
}
