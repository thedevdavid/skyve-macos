import Foundation

/// What the old Load Order Tool left in the game's folders: its `LoadOrderTwo` folder in the
/// **Game data folder**, and its `.excluded` markers in package folders. Skyve migrates them
/// when it first starts (its `VersionUpdateService`, after moving `LoadOrderTwo` into the
/// **Skyve folder**); this app only reports them.
public struct LoadOrderToolLeftovers: Sendable, Equatable {
    /// `LoadOrderTwo/` in the **Game data folder**, when it is there.
    public var folder: URL?
    /// The **Packages** whose folder holds a `.excluded` marker.
    public var markedPackages: [Package.ID]

    public var isEmpty: Bool { folder == nil && markedPackages.isEmpty }
}

extension Core {
    /// Looks for what the old Load Order Tool left, without changing anything.
    public func loadOrderToolLeftovers(in library: Library) -> LoadOrderToolLeftovers {
        let folder = roots.gameData.appending(path: "LoadOrderTwo", directoryHint: .isDirectory)
        let marked = library.packages.filter { package in
            FileManager.default.fileExists(at: package.folder.appending(path: ".excluded"))
        }
        return LoadOrderToolLeftovers(
            folder: FileManager.default.directoryExists(at: folder) ? folder : nil,
            markedPackages: marked.map(\.id)
        )
    }
}
