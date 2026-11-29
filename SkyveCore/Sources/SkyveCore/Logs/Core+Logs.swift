import Foundation

/// The logs that help find a problem: the game's own log, the **Companion mod**'s logs, the
/// mods' logs and Steam's Workshop logs, with the game log's exceptions and errors.
public struct Logs: Sendable, Equatable {
    /// How many of the game log's issues are listed. A log can hold thousands of different
    /// messages, such as one localization error per missing id, and a list that long freezes
    /// the window that shows it.
    public static let listedIssueLimit = 50

    /// The game log first, then the Companion mod's, the mods' and Steam's logs, each group by
    /// name, then this app's own log. Only logs that exist are listed.
    public var files: [LogFile]
    /// The game log's exceptions, then its errors, each message once, most frequent first. Only
    /// the first ``listedIssueLimit`` are listed.
    public var gameLogIssues: [LogIssue]
    /// How many exception lines the game log has in all.
    public var exceptionCount: Int
    /// How many error lines the game log has in all.
    public var errorCount: Int
    /// How many different exception messages the game log has.
    public var distinctExceptionCount: Int
    /// How many different error messages the game log has.
    public var distinctErrorCount: Int

    /// The game's `Player.log`, when it exists.
    public var gameLog: LogFile? { Self.gameLog(in: files) }

    /// How many different messages ``gameLogIssues`` leaves out.
    public var unlistedIssueCount: Int { distinctExceptionCount + distinctErrorCount - gameLogIssues.count }

    /// The logs, with the totals of all the game log's issues and the first ``listedIssueLimit``
    /// of them.
    init(files: [LogFile], allGameLogIssues issues: [LogIssue]) {
        func occurrences(_ kind: LogIssue.Kind) -> Int { issues.filter { $0.kind == kind }.map(\.count).reduce(0, +) }
        self.files = files
        gameLogIssues = Array(issues.prefix(Self.listedIssueLimit))
        exceptionCount = occurrences(.exception)
        errorCount = occurrences(.error)
        distinctExceptionCount = issues.count { $0.kind == .exception }
        distinctErrorCount = issues.count { $0.kind == .error }
    }

    static func gameLog(in files: [LogFile]) -> LogFile? {
        files.first { $0.kind == .game && $0.name == LogLocations.gameLogName }
    }
}

/// One log file.
public struct LogFile: Sendable, Equatable, Identifiable {
    public var kind: LogKind
    /// The file name.
    public var name: String
    public var url: URL
    /// In bytes.
    public var size: Int64
    public var modified: Date?

    public var id: URL { url }
}

/// Who writes a log.
public enum LogKind: Sendable, Hashable, CaseIterable {
    /// The game, through Unity: `Player.log` and the previous session's `Player-prev.log`.
    case game
    /// The **Companion mod**: `SkyveMod.log` and `SkyveIPatch.log` in the game's `Logs` folder.
    case companionMod
    /// Another mod's log in the game app's `Contents` or `Contents/Logs` folder.
    case mod
    /// Steam's Workshop download logs.
    case steam
    /// This app's own log, in its storage.
    case app

    /// The group's name, which is also its folder in the log bundle.
    public var title: String {
        switch self {
        case .game: "Game"
        case .companionMod: "Companion mod"
        case .mod: "Mods"
        case .steam: "Steam"
        case .app: "skyve-macos"
        }
    }
}

/// An exception or error in the game log.
public struct LogIssue: Sendable, Equatable {
    public enum Kind: Sendable, Hashable {
        /// A .NET exception, with its stack trace when the log has one, or the runtime's
        /// report of an unhandled one.
        case exception
        /// A line the game or a mod logged as an error.
        case error
    }

    public var kind: Kind
    /// The line without its timestamp.
    public var message: String
    /// How many times the log has this message.
    public var count: Int
    /// The line number of its first occurrence, from 1.
    public var firstLine: Int
    /// The stack frames under its first occurrence. Empty for errors.
    public var stackTrace: [String]
}

/// A zip of the logs and a summary of the current state, with the home path, usernames,
/// Steam ids and Steam account ids taken out of every file. ``Core/saveLogBundle(_:to:)`` saves
/// it where the player chooses, outside every root.
public struct LogBundle: Sendable, Equatable {
    /// A suggested file name, such as `skyve-macos-logs-2026-11-26-0705.zip`.
    public var fileName: String
    /// The zip file's bytes.
    public var data: Data
    /// The paths inside the zip, in order: `Summary.txt` first.
    public var entryNames: [String]

    /// The file name for a bundle made at `date`, such as `skyve-macos-logs-2026-11-26-0705.zip`.
    public static func suggestedFileName(at date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        return "skyve-macos-logs-\(parts.year ?? 0)-\(two(parts.month))-\(two(parts.day))-\(two(parts.hour))\(two(parts.minute)).zip"
    }
}

extension Core {
    /// The logs that exist now, with the game log's exceptions and errors.
    public func logs() async -> Logs {
        let files = LogLocations(roots: roots).files()
        let data = Logs.gameLog(in: files).flatMap { try? Data(contentsOf: $0.url) }
        return Logs(files: files, allGameLogIssues: data.map { GameLogScan.issues(in: String(decoding: $0, as: UTF8.self)) } ?? [])
    }

    /// The log bundle as of `now`. Nothing is written.
    public func logBundle(now: Date = .now) async -> LogBundle {
        async let logs = logs()
        async let library = library()
        async let playsets = playsets()
        async let processes = processProbe.runningProcesses()
        let (readLibrary, readPlaysets) = await (library, playsets)
        let report = await compatibilityReport(scope: .installed, library: readLibrary, playsets: readPlaysets)
        var logPlayset = gameSideSnapshot(named: "LogProfile", lastUsed: PlaysetDocument.dotNetLocalTime(now, in: .current))
        // Skyve marks it temporary, so a Skyve that imports it deletes it at its next start.
        logPlayset.setBool("Temporary", to: true)
        return LogBundleBuilder(
            logs: await logs,
            library: readLibrary,
            playsets: readPlaysets,
            processes: await processes,
            compatibility: BundledCompatibilityReport(report),
            logPlayset: logPlayset.bytes,
            loadingScreenReport: latestLoadingScreenReport(),
            redaction: LogRedaction(roots: roots),
            now: now
        ).bundle()
    }

    /// Loading Screen Mod's newest assets report (`… Assets Report….htm`) in its report folder,
    /// as Skyve's log zip takes it.
    func latestLoadingScreenReport() -> URL? {
        guard let folder = loadingScreenReportFolder() else { return nil }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])) ?? []
        func modified(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return files
            .filter { $0.lastPathComponent.contains("Assets Report") && ["htm", "html"].contains($0.pathExtension.lowercased()) }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .max { modified($0) < modified($1) }
    }

    /// Saves the log bundle at `destination`, atomically, through the write gate: anywhere
    /// outside every root. Symbolic links are followed, and case and Unicode normalisation are
    /// ignored, as APFS does.
    public func saveLogBundle(_ bundle: LogBundle, to destination: URL) throws(ExportFailure) {
        try writeGate.export(bundle.data, to: destination, outside: roots)
    }
}
