import Foundation

/// The game log as Skyve's log zip simplifies it: `log_simple.txt`, the log without the lines
/// that never help find a problem, and `log_errors.txt`, its stack traces and its lines tagged
/// `[Warning]` or `[Error]`, each with the line that names it.
///
/// Skyve's rules, as its log zip applies them:
/// - a line is dropped when it is one of the game's or Steam's known harmless messages, with
///   the blank line after it; the first line always stays;
/// - a run of blank lines becomes one;
/// - a trace is a run of `at …`, `--- …` and `Crash!!!` lines, titled by the line before it
///   that has a `384,306ms | ` timestamp, looking at most three lines back; a trace of
///   `System.Environment.get_StackTrace()` is a log call's own stack, so it is left out;
/// - a `[Warning]` or `[Error]` line is one entry, titled the same way.
///
/// Both files have Windows line endings, as Skyve writes them.
struct SimplifiedGameLog {
    /// `log_simple.txt`.
    var simple: String
    /// `log_errors.txt`, or `nil` when the log has no traces, warnings or errors, as Skyve then
    /// leaves the file out.
    var errors: String?

    static let errorSeparator = "\r\n" + String(repeating: "*", count: 45) + "\r\n"

    init(_ text: String) {
        let lines = Self.collapsingBlankRuns(Self.withoutHarmlessLines(Self.lines(of: text)))
        simple = lines.joined(separator: "\r\n")
        let traces = Self.traces(in: lines)
        errors = traces.isEmpty ? nil : traces.map(\.text).joined(separator: Self.errorSeparator)
    }

    /// The lines as .NET's `File.ReadAllLines` splits them: at `\r\n`, `\n` or `\r`, with no
    /// empty line after a final line break.
    private static func lines(of text: String) -> [Substring] {
        var lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    private static func isBlank(_ line: Substring) -> Bool {
        line.allSatisfy(\.isWhitespace)
    }

    /// The game's and Steam's messages that never help find a problem.
    private static func isHarmless(_ line: Substring) -> Bool {
        let anywhere = [
            "DebugBindings.gen.cpp Line: 51", "[PlatformService, Native - public]", "m_SteamUGCRequestMap error",
            "(this message is harmless)", "PopsApi:", "GfxDevice", "SteamHelper+DLC_BitMask",
        ]
        let starts = ["Fallback handler", "Assembly ", "No source files found:", "d3d11: failed", "(Filename:  Line: "]
        let ends = [" [Packer - public]", " [Mods - public]"]
        return anywhere.contains { line.contains($0) } || starts.contains { line.hasPrefix($0) } || ends.contains { line.hasSuffix($0) }
    }

    /// Without the harmless lines and the blank line after each, the first line kept whatever
    /// it is. Skyve removes them from the end backwards, so the blank line it drops is the next
    /// line still kept after a harmless one.
    private static func withoutHarmlessLines(_ lines: [Substring]) -> [Substring] {
        guard let first = lines.first else { return [] }
        // The lines kept so far, the earliest last.
        var kept: [Substring] = []
        for line in lines.dropFirst().reversed() {
            if isHarmless(line) {
                if let next = kept.last, isBlank(next) { kept.removeLast() }
            } else {
                kept.append(line)
            }
        }
        kept.append(first)
        return kept.reversed()
    }

    /// Each run of blank lines after the first line as one blank line.
    private static func collapsingBlankRuns(_ lines: [Substring]) -> [Substring] {
        var kept: [Substring] = []
        var laterIsBlank = false
        for (index, line) in lines.enumerated().reversed() {
            let blank = isBlank(line)
            if index > 0, blank, laterIsBlank { continue }
            kept.append(line)
            laterIsBlank = blank
        }
        return kept.reversed()
    }

    /// One entry of `log_errors.txt`.
    private struct Trace {
        var isCrash: Bool
        var timestamp = "N/A"
        var title = ""
        var frames: [String] = []

        /// The entry titled by a timestamped line among the three before `index`, or by the
        /// line just before it.
        init(_ lines: [Substring], before index: Int, isCrash: Bool) {
            self.isCrash = isCrash
            for back in 1...3 where index - back >= 0 {
                let candidate = lines[index - back].trimmingCharacters(in: .whitespacesAndNewlines)
                guard let (stamp, rest) = SimplifiedGameLog.timestamped(candidate) else { continue }
                // Skyve adds an `@` here and again when it writes the entry.
                timestamp = "@\(stamp)"
                title = rest
                // The lines between the title and `index`, in Skyve's order: the nearest first.
                frames = (1..<back).map { lines[index - $0].trimmingCharacters(in: .whitespacesAndNewlines) }
                return
            }
            if index > 0 { title = lines[index - 1].trimmingCharacters(in: .whitespacesAndNewlines) }
        }

        mutating func add(_ frame: Substring) {
            var frame = String(frame)
            if frame.contains("[0x00") { frame = frame.replacing(/\[0x00.+>:0/, with: "") }
            frames.append(frame.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var text: String {
            "\(isCrash ? "Crash" : "Error") @\(timestamp)\t-\t\(title)\r\n\r\n" + frames.map { "\t\($0)" }.joined(separator: "\r\n")
        }
    }

    private static func traces(in lines: [Substring]) -> [Trace] {
        var traces: [Trace] = []
        var current: Trace?
        for (index, line) in lines.enumerated() {
            let trimmed = line.drop(while: \.isWhitespace)
            let isFrame = line.hasPrefix("Crash!!!") || trimmed.hasPrefix("at ") || (trimmed.hasPrefix("--") && current != nil)
            guard isFrame else {
                if let trace = current, !trace.title.contains("System.Environment.get_StackTrace()") { traces.append(trace) }
                current = nil
                if line.contains("[Warning]") || line.contains("[Error]") {
                    traces.append(Trace(lines, before: index + 1, isCrash: false))
                }
                continue
            }
            if current == nil { current = Trace(lines, before: index, isCrash: line.hasPrefix("Crash!!!")) }
            current?.add(line)
        }
        if let current { traces.append(current) }
        return traces
    }

    /// A line's `384,306ms` timestamp and the rest after its `ms | `, or `nil` without one.
    static func timestamped(_ line: String) -> (stamp: String, rest: String)? {
        let digits = line.prefix { $0.isNumber || $0 == "," || $0 == "." }
        guard !digits.isEmpty, line[digits.endIndex...].hasPrefix("ms | ") else { return nil }
        return ("\(digits)ms", String(line[line.index(digits.endIndex, offsetBy: 5)...]))
    }
}
