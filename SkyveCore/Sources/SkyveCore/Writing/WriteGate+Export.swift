import Foundation

extension WriteGate {
    /// Asks to save a file the player exports, such as the log bundle, at `file`. Allowed
    /// anywhere outside every root: the game install, Steam, the **Workshop folder**, the
    /// **Game data folder**, CrossOver's bottles and Unity's logs folder.
    ///
    /// Paths are compared after following symbolic links, ignoring case and Unicode
    /// normalisation as APFS does. The app's own storage folder is not a root, so it is allowed.
    func authorizeExport(to file: URL, outside roots: Roots) throws(ExportFailure) {
        let destination = Self.resolved(file)
        for root in roots.everyRoot {
            let folder = Self.resolved(root)
            let prefix = folder.hasSuffix("/") ? folder : folder + "/"
            if destination == folder || destination.hasPrefix(prefix) {
                throw .insideRoot(destination: file, root: root)
            }
        }
    }

    /// Writes an exported file, such as the log bundle, atomically at `file` once
    /// ``authorizeExport(to:outside:)`` allows it. The write policy doesn't apply: an export
    /// never touches the game's or Skyve's files.
    func export(_ data: Data, to file: URL, outside roots: Roots) throws(ExportFailure) {
        try authorizeExport(to: file, outside: roots)
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            throw .failed(destination: file, reason: error.localizedDescription)
        }
    }

    /// The path with symbolic links followed in the part that exists, lowercased.
    private static func resolved(_ url: URL) -> String {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        var path = existing.resolvingSymlinksInPath().path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        for component in rest { path += "/" + component }
        return path.precomposedStringWithCanonicalMapping.lowercased()
    }
}

/// Why an exported file, such as the log bundle, was not saved.
public enum ExportFailure: Error, Equatable, CustomStringConvertible {
    /// The destination is inside `root`, and this app never writes there.
    case insideRoot(destination: URL, root: URL)
    /// Writing failed.
    case failed(destination: URL, reason: String)

    public var description: String {
        switch self {
        case .insideRoot(let destination, let root):
            "\(destination.lastPathComponent) would be saved inside \(root.path(percentEncoded: false)), and this app never writes there. Choose a folder outside the game's, Steam's and Skyve's folders."
        case .failed(let destination, let reason):
            "\(destination.lastPathComponent) could not be saved: \(reason)"
        }
    }
}
