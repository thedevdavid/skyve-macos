import Foundation
import Synchronization

/// An **Apply** asked for while the game or Skyve.exe was running. It is kept in the app's own
/// storage and nothing game-side is written until both have quit.
public struct PendingApply: Sendable, Equatable, Codable {
    /// The **Playset** to apply, named as its file names it.
    public var playsetName: String
    /// When the apply was asked for.
    public var recordedAt: Date
    /// The game paths of the installed mods and assets whose playset entries the apply leaves
    /// out, for a **Troubleshooting session** round. Empty for an ordinary apply.
    public var leftOutGamePaths: [String]
    /// The game paths of the installed mods and assets the apply adds to the playset, for a
    /// **Troubleshooting session** round that looks for an item the playset leaves out. Empty
    /// for an ordinary apply.
    public var addedGamePaths: [String]

    /// Whether the apply is a **Troubleshooting session** round rather than the playset as it is.
    public var isTroubleshootingRound: Bool { !leftOutGamePaths.isEmpty || !addedGamePaths.isEmpty }

    public init(playsetName: String, recordedAt: Date, leftOutGamePaths: [String] = [], addedGamePaths: [String] = []) {
        self.playsetName = playsetName
        self.recordedAt = recordedAt
        self.leftOutGamePaths = leftOutGamePaths
        self.addedGamePaths = addedGamePaths
    }
}

/// What ``Core/pendingApplyUpdates()`` reports.
public enum PendingApplyUpdate: Sendable, Equatable {
    /// The **Pending apply** recorded now, or `nil` when there is none. Yielded first, then
    /// each time that changes.
    case status(PendingApply?)
    /// Both the game and Skyve.exe had quit, so the recorded apply ran and wrote these files.
    /// A ``status(_:)`` with `nil` follows.
    case applied(PendingApply, ApplyPreview)
    /// The recorded apply couldn't run. It stays recorded and is tried again on the next
    /// change, unless its playset no longer exists.
    case failed(PendingApply, reason: String)
}

/// The **Pending apply** record, `Apply/PendingApply.json` in the app's own storage folder.
/// Only this app writes it, through the ``WriteGate``'s app-storage check.
struct PendingApplyStore {
    var storage: URL?

    /// The file's path inside the app's storage folder.
    static let relativePath = "Apply/PendingApply.json"

    private var file: URL? { storage?.appending(path: Self.relativePath) }

    func read() -> PendingApply? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? Self.decoder.decode(PendingApply.self, from: data)
    }

    /// Records `pending`, replacing any earlier record.
    func record(_ pending: PendingApply, gate: WriteGate) throws {
        guard let file else { throw OutsideAppStorage(file: URL(filePath: Self.relativePath)) }
        try gate.writeJSONToAppStorage(pending, at: file, in: storage, dateEncodingStrategy: .iso8601)
    }

    /// Removes the record, if there is one.
    func clear(gate: WriteGate) throws {
        guard let file else { return }
        try gate.removeFromAppStorage(file, in: storage)
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Tells every ``Core/pendingApplyUpdates()`` stream of one core that the record changed. The
/// ``WriteGate`` holds the one instance.
/// Only this process writes the record, so no file watching is needed.
final class PendingApplyRecordChanges: Sendable {
    private let listeners = Mutex<[UUID: AsyncStream<Void>.Continuation]>([:])

    /// A stream that yields each time the record changes, from the moment of this call.
    func stream() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        listeners.withLock { $0[id] = continuation }
        continuation.onTermination = { [weak self] _ in
            _ = self?.listeners.withLock { $0.removeValue(forKey: id) }
        }
        return stream
    }

    func notify() {
        for continuation in listeners.withLock({ Array($0.values) }) {
            continuation.yield()
        }
    }
}
