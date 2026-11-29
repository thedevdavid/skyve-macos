import AppKit
import Foundation

/// What launching the game would do now: the command to run, or why it can't run.
public enum LaunchPlan: Sendable, Equatable {
    case ready(LaunchCommand)
    case blocked(LaunchBlocker)
}

/// The command that starts the game with the **Current playset**'s launch options.
public struct LaunchCommand: Sendable, Equatable {
    /// `steam_osx` inside Steam.app, or the game's `Cities_Loader.sh`.
    public var executable: URL
    /// The arguments, one element each, passed as they are with no shell in between.
    public var arguments: [String]
    /// The folder the command runs in: the executable's own, as Skyve runs it.
    public var workingDirectory: URL
    /// The **Current playset** whose launch options were used, or `nil` when there is none.
    public var playsetName: String?
    /// The playset's Unity profiler option. With it or Debug Mono the game runs Unity's
    /// development player, which ``Core/launch(_:)`` puts in place first, and with neither the
    /// normal one, which it puts back.
    public var unityProfiler: Bool
    /// The playset's Debug Mono option: ``Core/launch(_:)`` turns the development player's
    /// Mono debugger agent on, so Rider or VS Code can attach, or back off.
    public var debugMono: Bool
    /// With Debug Mono on, the FPS Booster package when it is **Included** and **Enabled**.
    /// Skyve offers to exclude it before such a launch.
    public var fpsBooster: Package.ID?
}

/// Why the game can't be launched now.
public enum LaunchBlocker: Error, Sendable, Equatable {
    case gameRunning
    /// Steam.app has no `steam_osx` at this path.
    case steamMissing(URL)
    /// The playset asks for the game's own loader, and it isn't at this path.
    case gameLoaderMissing(URL)
    /// `CurrentPlayset` names a playset that has no file, so its launch options are unknown.
    case currentPlaysetMissing(String)
    /// The **Current playset**'s file exists but can't be read, so its launch options are unknown.
    case currentPlaysetUnreadable(String)
    /// The game's player couldn't be set up for the Unity profiler or Debug Mono option, or
    /// put back.
    case developmentPlayer(DevelopmentPlayerFailure)
}

extension Core {
    /// Where Steam.app is installed: wherever Launch Services finds it, else `/Applications`.
    public static func installedSteamApp() -> URL {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam")
            ?? URL(filePath: "/Applications/Steam.app", directoryHint: .isDirectory)
    }

    /// A playset file's launch options, or `nil` when it can't be read. Synchronous, so the
    /// async ``launchPlan(steamApp:refreshWorkshopPlaysets:)`` holds no `do`/`catch`: a throwing
    /// call caught inside it crashes the Release optimizer's coroutine split.
    private static func launchOptions(in file: URL) -> LaunchOptions? {
        guard let data = try? Data(contentsOf: file), let document = try? NewtonsoftJSON(parsing: data) else { return nil }
        return try? PlaysetFields(document).launchOptions
    }

    /// The command that would launch the game with the **Current playset**'s launch options,
    /// as Skyve builds it. It reads only `CurrentPlayset`, that one playset file and the
    /// process table, and runs nothing.
    ///
    /// `refreshWorkshopPlaysets` names the playsets whose launch adds `-refreshWorkshop`.
    /// Skyve keeps that option outside the playset file, so the caller keeps it too.
    public func launchPlan(steamApp: URL, refreshWorkshopPlaysets: Set<String> = []) async -> LaunchPlan {
        if await processProbe.runningProcesses().isGameRunning { return .blocked(.gameRunning) }

        var playsetName: String?
        var options = LaunchOptions()
        if let currentName = PlaysetsReader.currentPlaysetName(in: roots) {
            guard let file = PlaysetsReader.playsetFile(named: currentName, in: roots) else {
                return .blocked(.currentPlaysetMissing(currentName))
            }
            playsetName = PlaysetsReader.playsetName(of: file)
            guard let read = Self.launchOptions(in: file) else {
                return .blocked(.currentPlaysetUnreadable(PlaysetsReader.playsetName(of: file)))
            }
            options = read
        }

        if options.unityProfiler || options.debugMono, !(await unityDevelopmentPlayerImported()) {
            return .blocked(.developmentPlayer(.notImported))
        }

        let executable = options.useCitiesExe
            ? roots.gameInstall.appending(path: "Cities_Loader.sh")
            : steamApp.appending(path: "Contents/MacOS/steam_osx")
        guard FileManager.default.fileExists(atPath: executable.path(percentEncoded: false)) else {
            return .blocked(options.useCitiesExe ? .gameLoaderMissing(executable) : .steamMissing(executable))
        }

        return .ready(LaunchCommand(
            executable: executable,
            arguments: LaunchArguments(options, refreshWorkshop: playsetName.map(refreshWorkshopPlaysets.contains) ?? false).arguments,
            workingDirectory: executable.deletingLastPathComponent(),
            playsetName: playsetName,
            unityProfiler: options.unityProfiler,
            debugMono: options.debugMono,
            fpsBooster: options.debugMono ? await includedFPSBooster() : nil
        ))
    }

    /// Runs a launch command. This is the only place the app starts the game.
    ///
    /// It checks the process table again first, and throws ``LaunchBlocker/gameRunning`` when
    /// the game has started since the plan was made. Then it sets the game's player up for the
    /// command's Unity profiler and Debug Mono options, and throws
    /// ``LaunchBlocker/developmentPlayer(_:)`` when it can't, so the game never starts with the
    /// wrong player. It doesn't wait for the command.
    public func launch(_ command: LaunchCommand) async throws {
        if await processProbe.runningProcesses().isGameRunning { throw LaunchBlocker.gameRunning }
        do {
            try await setUpGamePlayer(unityProfiler: command.unityProfiler, debugMono: command.debugMono)
        } catch {
            throw LaunchBlocker.developmentPlayer(error)
        }
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = command.workingDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}
