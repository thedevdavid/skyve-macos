import Foundation

/// Every file and folder under a folder, with its size and modification date, so a test can
/// assert that a call changed nothing there.
struct FolderSnapshot: Equatable, CustomStringConvertible {
    struct Entry: Equatable {
        var size: Int?
        var modified: Date?
    }

    var entries: [String: Entry]

    init(_ folder: URL) throws {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let base = folder.standardizedFileURL.path(percentEncoded: false)
        var entries: [String: Entry] = [:]
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys)
        while let url = enumerator?.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: Set(keys))
            let path = url.standardizedFileURL.path(percentEncoded: false)
            entries[String(path.dropFirst(base.count))] = Entry(size: values.fileSize, modified: values.contentModificationDate)
        }
        self.entries = entries
    }

    var description: String { "\(entries.count) entries" }
}
