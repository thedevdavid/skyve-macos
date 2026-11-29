import Foundation

extension Core {
    /// Saves a copy of a playset's file at `destination`, with its bytes, anywhere outside
    /// every root, through the write gate's export. An export never touches the game's or
    /// Skyve's files, so it works in **Read-only mode** and while Skyve.exe or the game runs.
    /// Skyve itself has no such export: its sharing goes through its server.
    public func exportPlayset(named name: String, to destination: URL) throws(PlaysetEditFailure) {
        let file = try existingPlaysetFile(named: name)
        let bytes: Data
        do {
            bytes = try Data(contentsOf: file)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        do throws(ExportFailure) {
            try writeGate.export(bytes, to: destination, outside: roots)
        } catch {
            throw .export(error)
        }
    }
}
