import Foundation
import Synchronization

/// Whether the ``WriteGate`` may write the game's and Skyve's files at all.
///
/// The app passes the policy its **Read-only mode** setting gives, through
/// ``Core/open(roots:processProbe:writePolicy:)``, and changes it with
/// ``Core/setWritePolicy(_:)`` when the player turns the setting on or off. The frozen
/// ``Core/open(roots:processProbe:)`` refuses.
public enum WritePolicy: Sendable, Equatable {
    /// Every write to the game's and Skyve's files is refused with
    /// ``ReadOnlyReason/readOnlyModeOn``.
    case refusing
    /// Writes are allowed while Skyve.exe isn't running.
    case allowing
}

/// The policy one core's gate writes under now. Every copy of the core shares it, so a change
/// reaches every model at once, and the coexistence state is looked at again.
final class WritePolicySwitch: Sendable {
    private let policy: Mutex<WritePolicy>
    private let listeners = Mutex<[UUID: AsyncStream<Void>.Continuation]>([:])

    init(_ policy: WritePolicy) {
        self.policy = Mutex(policy)
    }

    var current: WritePolicy { policy.withLock { $0 } }

    func set(_ new: WritePolicy) {
        let changed = policy.withLock { policy in
            defer { policy = new }
            return policy != new
        }
        guard changed else { return }
        for continuation in listeners.withLock({ Array($0.values) }) {
            continuation.yield()
        }
    }

    /// A stream that yields each time the policy changes, from the moment of this call.
    func changes() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        listeners.withLock { $0[id] = continuation }
        continuation.onTermination = { [weak self] _ in
            _ = self?.listeners.withLock { $0.removeValue(forKey: id) }
        }
        return stream
    }
}
