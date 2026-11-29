import Foundation

/// Splits a log into its traces, as Skyve's Help & Logs viewer does.
///
/// - First it drops the lines Skyve calls noise: Unity's `DebugBindings.gen.cpp Line: 51` and
///   `(Filename:  Line: …)` lines, Steam's and the Paradox launcher's chatter, the assembly list
///   and the lines the game tags `[Packer - public]` or `[Mods - public]`, each with one blank
///   line after it. Then runs of blank lines become one.
/// - A stack trace is a `Crash!!!` line or a run of `at …` lines, with `--- …` lines inside it.
///   It is titled by the nearest of the three lines above it that has the game's `384,306ms | `
///   timestamp, and the lines between go first in its trace; with none, by the line just above.
///   A stack that `System.Environment.get_StackTrace()` printed on purpose isn't one.
/// - A line tagged `[Error]` or `[Warning]` is a trace of its own, titled the same way.
enum LogTraceReader {
    static func traces(in text: String, log: String) -> [LogTrace] {
        let lines = withoutRepeatedBlankLines(withoutNoise(text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)))

        var traces: [LogTrace] = []
        var open: LogTrace?
        func close() {
            if let trace = open, !trace.title.contains("System.Environment.get_StackTrace()") { traces.append(trace) }
            open = nil
        }
        for (index, line) in lines.enumerated() {
            let trimmed = line.drop { $0.isWhitespace }
            let isCrash = line.hasPrefix("Crash!!!")
            let isFrame = isCrash || trimmed.hasPrefix("at ") || (open != nil && trimmed.hasPrefix("--"))
            guard isFrame else {
                close()
                if line.contains("[Error]") || line.contains("[Warning]") {
                    traces.append(trace(log: log, kind: line.contains("[Error]") ? .error : .warning, lines: lines, above: index + 1))
                }
                continue
            }
            if open == nil { open = trace(log: log, kind: isCrash ? .crash : .exception, lines: lines, above: index) }
            open?.trace.append(line.replacing(/\[0x00.+>:0/, with: "").trimmingCharacters(in: .whitespaces))
        }
        close()
        return traces
    }

    /// A trace titled by the lines above `index`.
    private static func trace(log: String, kind: LogTrace.Kind, lines: [String], above index: Int) -> LogTrace {
        for distance in 1...3 where index - distance >= 0 {
            let line = lines[index - distance].trimmingCharacters(in: .whitespaces)
            if let match = line.prefixMatch(of: #/([\d,\.]+ms) \| /#) {
                let between = lines[(index - distance + 1)..<index].map { $0.trimmingCharacters(in: .whitespaces) }
                return LogTrace(log: log, kind: kind, title: String(line[match.range.upperBound...]), timestamp: String(match.output.1), trace: between)
            }
        }
        let title = index > 0 ? lines[index - 1].trimmingCharacters(in: .whitespaces) : ""
        return LogTrace(log: log, kind: kind, title: title, timestamp: nil, trace: [])
    }

    private static func isNoise(_ line: String) -> Bool {
        let anywhere = [
            "DebugBindings.gen.cpp Line: 51", "[PlatformService, Native - public]", "m_SteamUGCRequestMap error",
            "(this message is harmless)", "PopsApi:", "GfxDevice", "SteamHelper+DLC_BitMask",
        ]
        let starts = ["Fallback handler", "Assembly ", "No source files found:", "d3d11: failed", "(Filename:  Line: "]
        let ends = [" [Packer - public]", " [Mods - public]"]
        return anywhere.contains { line.contains($0) } || starts.contains { line.hasPrefix($0) } || ends.contains { line.hasSuffix($0) }
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

    /// The noise lines, each with a blank line after it, taken out. Skyve keeps the first line
    /// whatever it says, so this does too.
    private static func withoutNoise(_ lines: [String]) -> [String] {
        // Built from the end, so the last kept line is the one below.
        var kept: [String] = []
        for line in lines.dropFirst().reversed() {
            if isNoise(line) {
                if let below = kept.last, isBlank(below) { kept.removeLast() }
            } else {
                kept.append(line)
            }
        }
        return lines.prefix(1) + kept.reversed()
    }

    /// Each run of blank lines as one blank line.
    private static func withoutRepeatedBlankLines(_ lines: [String]) -> [String] {
        var kept: [String] = []
        var belowIsBlank = false
        for line in lines.dropFirst().reversed() where !(belowIsBlank && isBlank(line)) {
            kept.append(line)
            belowIsBlank = isBlank(line)
        }
        return lines.prefix(1) + kept.reversed()
    }
}
