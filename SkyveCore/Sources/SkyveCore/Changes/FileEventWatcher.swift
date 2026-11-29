import CoreServices
import Foundation

/// One raw FSEvents event.
struct FileEvent: Sendable {
    var path: String
    /// FSEvents dropped events or a watched root moved, so the folder must be rescanned.
    var mustRescan: Bool
}

/// An FSEvents stream over a set of folders, reporting file-level events in batches.
///
/// FSEvents waits ``latency`` after the first event of a burst and hands over everything
/// from that window at once, which is the coalescing. There is no timer of our own.
final class FileEventWatcher: @unchecked Sendable {
    /// How long FSEvents gathers a burst before delivering it.
    static let latency: CFTimeInterval = 0.3

    private let queue = DispatchQueue(label: "skyve-macos.file-events")
    private let handler: @Sendable ([FileEvent]) -> Void
    // Touched only on `queue`, after `init`.
    private var stream: FSEventStreamRef?

    /// Starts watching `paths`, or returns `nil` if FSEvents refuses them.
    init?(paths: [String], handler: @escaping @Sendable ([FileEvent]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<FileEventWatcher>.fromOpaque(info).retain()
                return UnsafeRawPointer(info)
            },
            release: { info in
                guard let info else { return }
                Unmanaged<FileEventWatcher>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
        )
        guard let stream = FSEventStreamCreate(
            nil,
            { _, info, count, paths, flags, _ in
                guard let info else { return }
                let watcher = Unmanaged<FileEventWatcher>.fromOpaque(info).takeUnretainedValue()
                let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
                let rescanFlags = FSEventStreamEventFlags(
                    kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                        | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged
                )
                let events = paths.prefix(count).enumerated().map { index, path in
                    FileEvent(path: path, mustRescan: flags[index] & rescanFlags != 0)
                }
                watcher.handler(events)
            },
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            Self.latency,
            flags
        ) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    /// Stops and releases the stream. Safe to call more than once.
    func stop() {
        queue.async { [self] in
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
}
