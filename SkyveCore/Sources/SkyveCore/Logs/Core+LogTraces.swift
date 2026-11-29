import Foundation

/// A log the player opened, as Skyve's Help & Logs viewer shows it: one trace per crash, stack
/// trace, error or warning.
public struct LogTraces: Sendable, Equatable {
    /// How many traces are listed. A game log can warn thousands of times, and a list that long
    /// freezes the window that shows it.
    public static let listedTraceLimit = 1000

    /// The opened file's name.
    public var fileName: String
    /// The logs read: the file itself, or a zip's `.log` files and Skyve's `log.txt` by their paths inside it.
    public var logs: [String]
    /// At most ``listedTraceLimit`` traces, in the order the logs have them. When there are more,
    /// crashes are kept first, then stack traces, errors and warnings, so a crash at the end of
    /// a log that warned thousands of times is still listed.
    public var traces: [LogTrace]
    /// How many traces the logs have in all.
    public var traceCount: Int

    init(fileName: String, logs: [String], allTraces: [LogTrace]) {
        self.fileName = fileName
        self.logs = logs
        traceCount = allTraces.count
        guard allTraces.count > Self.listedTraceLimit else {
            traces = allTraces
            return
        }
        let kept = allTraces.indices.sorted { (allTraces[$0].kind.rank, $0) < (allTraces[$1].kind.rank, $1) }.prefix(Self.listedTraceLimit)
        traces = kept.sorted().map { allTraces[$0] }
    }
}

/// A crash, stack trace, error or warning in a log.
public struct LogTrace: Sendable, Equatable {
    public enum Kind: Sendable, Hashable {
        /// A stack that starts with the runtime's `Crash!!!` line.
        case crash
        /// A stack of `at …` frames, such as an exception's.
        case exception
        /// A line tagged `[Error]`.
        case error
        /// A line tagged `[Warning]`.
        case warning

        /// Which traces a long log keeps listed first.
        var rank: Int {
            switch self {
            case .crash: 0
            case .exception: 1
            case .error: 2
            case .warning: 3
            }
        }
    }

    /// The log it is in: the file's name, or its path inside a zip.
    public var log: String
    public var kind: Kind
    /// The line it is titled by, without its timestamp.
    public var title: String
    /// The game's timestamp on the title line, such as `384,306ms`, when it has one.
    public var timestamp: String?
    /// The lines under the title: a stack's frames, without their `[0x00000] in <filename unknown>:0`.
    public var trace: [String]

    public init(log: String, kind: Kind, title: String, timestamp: String?, trace: [String]) {
        self.log = log
        self.kind = kind
        self.title = title
        self.timestamp = timestamp
        self.trace = trace
    }
}

/// Why a log couldn't be opened.
public enum LogTraceFailure: Error, Sendable, Equatable {
    /// The file isn't a `.log` or a `.zip`, the two Skyve opens.
    case notALogOrZip
    /// The file couldn't be read.
    case unreadable
    /// The `.zip` is cut short or damaged, or stores its logs in a way this app doesn't read.
    case damagedZip
}

extension Core {
    /// The traces in a `.log`, or in every `.log` inside a `.zip`, such as a log bundle, and
    /// the `log.txt` of Skyve's log zip. It reads
    /// the file wherever it is, and writes nothing.
    public func logTraces(in file: URL) async throws(LogTraceFailure) -> LogTraces {
        let isZip: Bool
        switch file.pathExtension.lowercased() {
        case "log": isZip = false
        case "zip": isZip = true
        default: throw .notALogOrZip
        }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw .unreadable }
        let fileName = file.lastPathComponent
        guard isZip else {
            return LogTraces(fileName: fileName, logs: [fileName], allTraces: LogTraceReader.traces(in: String(decoding: data, as: UTF8.self), log: fileName))
        }
        do throws(ZipReader.Damaged) {
            let zip = try ZipReader(data)
            // Skyve's own log zip names the game log `log.txt`.
            let logs = zip.entries.filter { $0.name.lowercased().hasSuffix(".log") || $0.name == "log.txt" }
            var traces: [LogTrace] = []
            for entry in logs {
                traces += LogTraceReader.traces(in: String(decoding: try zip.contents(of: entry), as: UTF8.self), log: entry.name)
            }
            return LogTraces(fileName: fileName, logs: logs.map(\.name), allTraces: traces)
        } catch {
            throw .damagedZip
        }
    }
}
