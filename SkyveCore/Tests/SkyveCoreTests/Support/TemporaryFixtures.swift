import FixtureSupport
import SkyveCore
import Foundation

/// A private copy of the committed fixtures in a new temporary folder, for tests that change
/// files. It is deleted when the value goes away.
final class TemporaryFixtures {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "skyve-fixtures-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: FixtureLayout.committedFolder, to: folder)
    }

    var roots: Roots { FixtureLayout.roots(in: folder) }

    func url(_ path: String) -> URL {
        folder.appending(path: path)
    }

    func remove(_ path: String) throws {
        try FileManager.default.removeItem(at: url(path))
    }

    func move(_ path: String, to destination: String) throws {
        try FileManager.default.createDirectory(at: url(destination).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url(path), to: url(destination))
    }

    func write(_ text: String, to path: String) throws {
        try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url(path))
    }

    func read(_ path: String) throws -> String {
        try String(decoding: Data(contentsOf: url(path)), as: UTF8.self)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}
