import AppKit

/// One run of Steam's `steam_osx` that the player starts from the app, as its arguments.
///
/// Tests only build these. ``run(_:)`` runs them when the player clicks.
public struct WorkshopSteamCommand: Sendable, Hashable {
    /// The arguments for `Steam.app/Contents/MacOS/steam_osx`, each passed as one argument.
    public var arguments: [String]

    /// The most items one console command downloads, as Skyve sends them.
    static let downloadsPerCommand = 20

    /// Asks a running Steam to download the items again, as Skyve does: newest-queued first,
    /// 20 items per `steam://open/console` command, then Steam's downloads page. The console
    /// commands go as one separate argument with a leading space, which macOS Steam runs.
    public static func redownload(_ ids: [WorkshopID]) -> [WorkshopSteamCommand] {
        guard !ids.isEmpty else { return [] }
        let consoles = Array(ids.reversed()).chunks(ofCount: downloadsPerCommand).map { chunk in
            WorkshopSteamCommand(arguments: [
                "steam://open/console",
                chunk.map { " +workshop_download_item \(SteamLibraries.gameAppID) \($0)" }.joined(),
            ])
        }
        return consoles + [WorkshopSteamCommand(arguments: ["steam://open/downloads"])]
    }
}

/// Why a ``WorkshopSteamCommand`` could not be run.
public enum WorkshopSteamCommandError: Error, Equatable, CustomStringConvertible {
    case steamNotInstalled
    case couldNotStart(String)

    public var description: String {
        switch self {
        case .steamNotInstalled: "Steam is not installed"
        case .couldNotStart(let reason): "Steam could not be started: \(reason)"
        }
    }
}

extension WorkshopSteamCommand {
    static let steamBundleID = "com.valvesoftware.steam"

    /// Runs `commands` with Steam's `steam_osx`, in order and a moment apart, as Skyve does.
    /// Only for a player's click: it starts Steam if it isn't running. Tests never call it.
    public static func run(_ commands: [WorkshopSteamCommand]) async throws(WorkshopSteamCommandError) {
        guard let steam = steamApp() else { throw .steamNotInstalled }
        let executable = steam.appending(path: "Contents/MacOS/steam_osx")
        for (index, command) in commands.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(250)) }
            let process = Process()
            process.executableURL = executable
            process.arguments = command.arguments
            do { try process.run() } catch { throw .couldNotStart(error.localizedDescription) }
        }
    }

    /// Steam.app, found by Launch Services from its bundle id.
    private static func steamApp() -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: steamBundleID)
    }
}
