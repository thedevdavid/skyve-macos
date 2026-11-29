import Foundation

/// What writing one file would do, under the no-rewrite rule: a file whose bytes would not
/// change is not rewritten, so it keeps its modification date.
public enum FileWrite: Sendable, Equatable {
    /// The new bytes equal the existing ones, so the file is not rewritten.
    case unchanged
    /// The file would be rewritten with these bytes.
    case rewritten(Data)

    package init(existing: Data?, new: Data) {
        self = existing == new ? .unchanged : .rewritten(new)
    }
}

/// One file the ``WriteGate`` is asked to write.
struct PlannedWrite: Sendable, Equatable {
    var file: URL
    var write: FileWrite
}

/// Why the ``WriteGate`` wrote nothing, or stopped part way.
public enum WriteFailure: Error, Sendable, Equatable {
    /// The gate refused: the app is in **Read-only mode**.
    case refused(ReadOnlyReason)
    /// The game is running, and this write waits until it has quit.
    case gameRunning
    /// A file couldn't be written. When the write was being staged, every original file is
    /// intact.
    case failed(path: String, reason: String)

    public var message: String {
        switch self {
        case .refused(let reason): reason.message
        case .gameRunning: "The game is running"
        case .failed(let path, let reason): "Couldn't write \(path): \(reason)"
        }
    }
}
