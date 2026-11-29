import Foundation

/// Builds the log bundle: `Summary.txt`; the game log simplified and its errors, as Skyve's
/// `log_simple.txt` and `log_errors.txt`; each log in a folder named for who wrote it, this
/// app's own included; Skyve's `Skyve/CompatibilityReport.json` and `Skyve/LogProfile.json`;
/// and Loading Screen Mod's latest assets report. Every file goes through the
/// ``LogRedaction``, its name included.
struct LogBundleBuilder {
    var logs: Logs
    var library: Library
    var playsets: Playsets
    var processes: RunningProcesses
    var compatibility: BundledCompatibilityReport
    /// What the **Game-side files** load now, as the playset Skyve's log zip holds.
    var logPlayset: Data
    /// Loading Screen Mod's newest assets report, if any.
    var loadingScreenReport: URL?
    var redaction: LogRedaction
    var now: Date

    static let compatibilityReportName = "Skyve/CompatibilityReport.json"
    static let logPlaysetName = "Skyve/LogProfile.json"
    static let loadingScreenFolder = "Loading Screen Mod"

    /// A log longer than this is cut to its last part, which holds the latest session.
    static let maximumLogSize = 16 * 1024 * 1024
    /// How many of the game log's issues the summary lists.
    static let summarisedIssues = 25

    func bundle() -> LogBundle {
        var zip = ZipArchive(modified: now)
        func add(_ name: String, _ text: String) {
            zip.add(redaction.redact(name), Data(redaction.redact(text).utf8))
        }
        let texts = logs.files.compactMap { file in (try? Data(contentsOf: file.url)).map { (file, Self.lastPart(of: $0)) } }
        add("Summary.txt", summary)
        if let gameLog = texts.first(where: { $0.0 == logs.gameLog }) {
            let simplified = SimplifiedGameLog(gameLog.1)
            add("log_simple.txt", simplified.simple)
            if let errors = simplified.errors { add("log_errors.txt", errors) }
        }
        for (file, text) in texts {
            add("\(file.kind.title)/\(file.name)", text)
        }
        add(Self.compatibilityReportName, compatibility.json)
        add(Self.logPlaysetName, String(decoding: logPlayset, as: UTF8.self))
        if let report = loadingScreenReport, let data = try? Data(contentsOf: report) {
            add("\(Self.loadingScreenFolder)/\(report.lastPathComponent)", Self.lastPart(of: data))
        }
        return LogBundle(fileName: LogBundle.suggestedFileName(at: now), data: zip.data, entryNames: zip.entryNames)
    }

    /// The whole log, or for a long one its last ``maximumLogSize`` bytes from the first full
    /// line, so no character or path is cut in half.
    static func lastPart(of data: Data) -> String {
        guard data.count > maximumLogSize else { return String(decoding: data, as: UTF8.self) }
        let tail = data.suffix(maximumLogSize)
        let start = tail.firstIndex(of: UInt8(ascii: "\n")).map { tail.index(after: $0) } ?? tail.startIndex
        return String(decoding: tail[start...], as: UTF8.self)
    }

    var summary: String {
        let mods = library.packages.filter { $0.mod != nil }
        let included = mods.filter { $0.modState?.isIncluded ?? true }
        let enabled = included.filter { $0.modState?.enabled.isEnabled == true }
        let assets = library.packages.flatMap(\.assets)
        func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }

        var lines = [
            "skyve-macos log bundle",
            "Made: \(now.formatted(.iso8601))",
            "",
            "Current playset: \(playsets.currentPlaysetName ?? "none")",
            "Playsets: \(playsets.playsets.count)",
            "Game running: \(yesNo(processes.isGameRunning))",
            "Skyve.exe running: \(yesNo(processes.isSkyveRunning))",
            "Packages: \(library.packages.count)",
            "Mods: \(mods.count), \(included.count) included, \(enabled.count) included and enabled",
            "Assets: \(assets.count), \(assets.filter(\.isIncluded).count) included",
        ]
        lines += library.gameSideProblems.map { "Problem: \($0)" }
        lines += playsets.problems.map { "Problem: \($0)" }
        lines += [
            "",
            logs.gameLog == nil
                ? "Game log: not found"
                : "Game log: \(logs.exceptionCount) exceptions (\(logs.distinctExceptionCount) different), \(logs.errorCount) errors (\(logs.distinctErrorCount) different)",
        ]
        for issue in logs.gameLogIssues.prefix(Self.summarisedIssues) {
            lines.append("  \(issue.count)× line \(issue.firstLine): \(issue.message)")
            lines += issue.stackTrace.prefix(3).map { "      \($0)" }
        }
        lines += [
            "",
            "Compatibility report: \(compatibility.items.count) items at warning level and up (\(compatibility.items.count(where: \.isSnoozed)) snoozed)",
            "Loading Screen Mod report: \(loadingScreenReport?.lastPathComponent ?? "none")",
        ]
        lines += ["", "Files:"]
        for file in logs.files {
            let modified = file.modified.map { $0.formatted(.iso8601) } ?? "unknown"
            let cut = file.size > Self.maximumLogSize ? ", last \(Self.maximumLogSize / 1024 / 1024) MB only" : ""
            lines.append("  \(file.kind.title)/\(file.name): \(file.size) bytes, modified \(modified)\(cut)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
