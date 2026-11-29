import Foundation

extension Roots {
    /// A path as the app shows it to the player.
    ///
    /// Under the game install, the **Workshop folder** or the **Game data folder**, and under
    /// Steam's folder when the game install is inside it, the path starts as the game names
    /// that root (``seenByGame``). On this Mac's own folders that is the path itself. On a
    /// copy whose files name other paths, such as the fixtures' `/Users/fixture`, the player
    /// sees those paths, not the copy's temporary folder; a path under the copy's other roots
    /// starts with `…/` and the root's folder name. Anything else is shown as it is.
    public func shownPath(of url: URL) -> String {
        let path = url.path(percentEncoded: false)
        for (root, shown) in shownRoots where path == root || path.hasPrefix(root + "/") {
            return shown + path.dropFirst(root.count)
        }
        return path
    }

    /// Each root's path, without a trailing slash, and how it is shown, longest path first.
    private var shownRoots: [(root: String, shown: String)] {
        let seen = seenByGame
        var roots: [(root: String, shown: String)] = [
            (Self.plainPath(gameInstall), seen.gameInstall),
            (Self.plainPath(workshop), seen.workshop),
            (Self.plainPath(gameData), seen.gameData),
        ]
        let steamPath = Self.plainPath(steam)
        let install = Self.plainPath(gameInstall)
        if install.hasPrefix(steamPath + "/") {
            let inside = install.dropFirst(steamPath.count)
            if seen.gameInstall.hasSuffix(inside) {
                roots.append((steamPath, String(seen.gameInstall.dropLast(inside.count))))
            }
        }
        if gamePaths != nil {
            for other in [crossOverBottles, appStorage].compactMap(\.self) {
                roots.append((Self.plainPath(other), "…/" + other.lastPathComponent))
            }
        }
        return roots.sorted { $0.root.count > $1.root.count }
    }

    private static func plainPath(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
