import Foundation
import Synchronization

/// This app's own log, `Logs/skyve-macos.log` in the app's storage: one line for each thing it
/// did that matters for support, such as an **Apply**, a launch, a refusal or a failure. It
/// keeps only its last ``maximumSize`` bytes, from a full line, so it never grows without
/// bound. The log bundle includes it, redacted.
///
/// A line that can't be written is dropped: the log never stops what it records.
struct AppLog {
    static let relativePath = "Logs/skyve-macos.log"
    static let maximumSize = 256 * 1024

    var storage: URL?
    var gate: WriteGate

    var file: URL? { storage?.appending(path: Self.relativePath) }

    /// One read and rewrite at a time in this process, so no line is lost.
    private static let serialWrites = Mutex(())

    func record(_ message: String, at date: Date) {
        guard let file else { return }
        let line = "\(date.formatted(.iso8601)) \(message.replacing("\n", with: " "))\n"
        Self.serialWrites.withLock { _ in
            do {
                let earlier = (try? Data(contentsOf: file)) ?? Data()
                try gate.writeToAppStorage(Self.lastPart(of: earlier + Data(line.utf8)), at: file, in: storage)
            } catch {
                return
            }
        }
    }

    /// The whole log, or for a long one its last ``maximumSize`` bytes from the first full line.
    static func lastPart(of data: Data) -> Data {
        guard data.count > maximumSize else { return data }
        let tail = data.suffix(maximumSize)
        guard let newline = tail.firstIndex(of: UInt8(ascii: "\n")) else { return Data(tail) }
        return Data(tail[tail.index(after: newline)...])
    }
}

extension Core {
    var appLog: AppLog { AppLog(storage: roots.appStorage, gate: writeGate) }

    /// Records in the app's own log that the game was launched with `command`.
    public func recordLaunch(_ command: LaunchCommand, now: Date = .now) {
        let playset = command.playsetName.map { "with playset \"\($0)\"" } ?? "with no Current playset"
        let options = command.arguments.isEmpty ? "" : ", arguments \(command.arguments.joined(separator: " "))"
        appLog.record("Launch: started \(command.executable.lastPathComponent) \(playset)\(options)", at: now)
    }

    /// Records in the app's own log that a launch didn't start the game, and why.
    public func recordLaunchFailure(_ reason: String, now: Date = .now) {
        appLog.record("Launch: failed: \(reason)", at: now)
    }

    /// Records an **Apply**'s outcome in the app's own log. An apply that changed nothing
    /// isn't recorded, so it still writes nothing anywhere.
    func recordApply(of name: String, _ result: Result<ApplyOutcome, ApplyFailure>, at now: Date) {
        switch result {
        case .success(.applied(let preview)):
            let rewritten = preview.files.filter { $0.write != .unchanged }.map(\.file.relativePath)
            guard !rewritten.isEmpty else { return }
            appLog.record("Apply: applied playset \"\(preview.playsetName)\", rewrote \(rewritten.joined(separator: ", "))", at: now)
        case .success(.pending(let pending)):
            appLog.record("Apply: playset \"\(pending.playsetName)\" waits as a Pending apply until the game and Skyve.exe have quit", at: now)
        case .failure(let failure):
            appLog.record("Apply: playset \"\(name)\" not applied: \(failure.message)", at: now)
        }
    }
}
