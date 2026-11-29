import Foundation

/// Where each log is on a Mac.
///
/// The game is a Unity player, so its log is Unity's `Player.log`. The Companion mod and other
/// mods write theirs into the game app's `Contents/Logs` folder, a few into `Contents` itself.
/// Steam logs Workshop downloads in its `logs` folder. This app keeps its own log in its storage.
struct LogLocations {
    static let gameLogName = "Player.log"
    static let previousGameLogName = "Player-prev.log"
    /// The Companion mod's logs start with this.
    static let companionModPrefix = "Skyve"
    static let steamLogNames = ["workshop_log.txt", "content_log.txt"]

    var roots: Roots

    func files() -> [LogFile] {
        let contents = roots.gameInstall.appending(path: "Cities.app/Contents", directoryHint: .isDirectory)
        let gameLogs = [Self.gameLogName, Self.previousGameLogName].compactMap { name in
            roots.unityLogs.flatMap { file(.game, $0.appending(path: name)) }
        }
        let gameAppLogs = (logs(in: contents.appending(path: "Logs", directoryHint: .isDirectory)) + logs(in: contents))
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let companion = gameAppLogs.filter { $0.lastPathComponent.hasPrefix(Self.companionModPrefix) }.compactMap { file(.companionMod, $0) }
        let mods = gameAppLogs.filter { !$0.lastPathComponent.hasPrefix(Self.companionModPrefix) }.compactMap { file(.mod, $0) }
        let steam = Self.steamLogNames.compactMap { file(.steam, roots.steam.appending(path: "logs/\($0)")) }
        let app = roots.appStorage.flatMap { file(.app, $0.appending(path: AppLog.relativePath)) }
        return gameLogs + companion + mods + steam + [app].compactMap(\.self)
    }

    /// The `.log` files directly in a folder.
    private func logs(in folder: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        return contents.filter { $0.pathExtension.lowercased() == "log" }
    }

    private func file(_ kind: LogKind, _ url: URL) -> LogFile? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true
        else { return nil }
        return LogFile(kind: kind, name: url.lastPathComponent, url: url, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)
    }
}
