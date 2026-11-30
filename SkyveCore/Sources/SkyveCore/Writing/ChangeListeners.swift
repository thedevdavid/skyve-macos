import Foundation
import Synchronization

/// Streams that each yield when something one core holds changes, such as its write policy or
/// its **Pending apply** record. Only this process makes those changes, so no file watching
/// is needed.
final class ChangeListeners: Sendable {
    private let listeners = Mutex<[UUID: AsyncStream<Void>.Continuation]>([:])

    /// A stream that yields each time ``notify()`` is called, from the moment of this call.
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
