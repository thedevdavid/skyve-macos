import Foundation

/// Finds the exceptions and errors in the game's `Player.log`.
///
/// - An exception is a line that names a .NET exception type (`NullReferenceException: …`), the
///   runtime's `Receiving unhandled NULL exception`, or a `Crash!!!` line. The `at …` lines under
///   it are its stack trace.
/// - An error is a line tagged `[Error]`, or one that starts with `Error`, as the game's
///   localization errors do.
///
/// Lines are compared without the game's `384,306ms | ` timestamp.
enum GameLogScan {
    static func issues(in text: String) -> [LogIssue] {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var issues: [IssueKey: LogIssue] = [:]
        var index = 0
        while index < lines.count {
            let message = withoutTimestamp(lines[index])
            let number = index + 1
            index += 1
            guard let kind = kind(of: message) else { continue }
            var frames: [String] = []
            if kind == .exception {
                while index < lines.count, isStackFrame(lines[index]) {
                    frames.append(lines[index].trimmingCharacters(in: .whitespaces))
                    index += 1
                }
            }
            let key = IssueKey(kind: kind, message: String(message))
            if issues[key] == nil {
                issues[key] = LogIssue(kind: kind, message: key.message, count: 0, firstLine: number, stackTrace: frames)
            }
            issues[key]?.count += 1
        }
        return issues.values.sorted(by: isListedBefore)
    }

    /// Exceptions before errors, then the most frequent first, then by first appearance.
    private static func isListedBefore(_ lhs: LogIssue, _ rhs: LogIssue) -> Bool {
        if lhs.kind != rhs.kind { return lhs.kind == .exception }
        if lhs.count != rhs.count { return lhs.count > rhs.count }
        return lhs.firstLine < rhs.firstLine
    }

    private struct IssueKey: Hashable {
        var kind: LogIssue.Kind
        var message: String
    }

    private static func kind(of message: Substring) -> LogIssue.Kind? {
        if namesException(message) || message.hasPrefix("Crash!!!") || message == "Receiving unhandled NULL exception" {
            return .exception
        }
        if message.contains("[Error]") || message.hasPrefix("Error ") {
            return .error
        }
        return nil
    }

    /// Whether the line starts with an exception type name, such as
    /// `System.NullReferenceException: …` or a bare `InvalidOperationException`.
    private static func namesException(_ message: Substring) -> Bool {
        let type = message.prefix { $0 != ":" }
        guard type.hasSuffix("Exception"), let first = type.first, first.isLetter else { return false }
        return type.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "`" }
    }

    private static func isStackFrame(_ line: Substring) -> Bool {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        return trimmed.hasPrefix("at ") || trimmed.hasPrefix("--- ")
    }

    /// The line without a leading `384,306ms | `.
    private static func withoutTimestamp(_ line: Substring) -> Substring {
        let trimmed = line.trimmingSuffix { $0 == " " || $0 == "\r" }
        var index = trimmed.startIndex
        while index < trimmed.endIndex, trimmed[index].isNumber || trimmed[index] == "," || trimmed[index] == "." {
            index = trimmed.index(after: index)
        }
        guard index > trimmed.startIndex, trimmed[index...].hasPrefix("ms | ") else { return trimmed }
        return trimmed[trimmed.index(index, offsetBy: 5)...]
    }
}

private extension Substring {
    func trimmingSuffix(while predicate: (Character) -> Bool) -> Substring {
        var end = endIndex
        while end > startIndex, predicate(self[index(before: end)]) { end = index(before: end) }
        return self[..<end]
    }
}
