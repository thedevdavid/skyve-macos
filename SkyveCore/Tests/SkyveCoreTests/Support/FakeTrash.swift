import Foundation
import SkyveCore
import Synchronization

/// A Trash of the test's own, in a temporary folder, so no test fills the user's Trash. It
/// keeps every item it was given, in order.
final class FakeTrash: Trash {
    let folder: URL
    private let items = Mutex<[URL]>([])

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "skyve-trash-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// The items moved here, where they were.
    var moved: [URL] { items.withLock { $0 } }

    func moveToTrash(_ item: URL) throws -> URL {
        let destination = folder.appending(path: "\(UUID().uuidString)-\(item.lastPathComponent)")
        try FileManager.default.moveItem(at: item, to: destination)
        items.withLock { $0.append(item) }
        return destination
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}
