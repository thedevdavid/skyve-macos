import Foundation

/// What ``Core/cleanUpAfterStubRun(startedAt:packageCleanup:trash:)`` found.
public enum StubRunCleanup: Sendable, Equatable {
    /// The **Companion mod** hasn't written `SubscriptionList.txt` since the stub run started.
    /// An older list is never acted on.
    case waitingForList
    /// The list written since then doesn't name the Companion mod, which wrote it and is always
    /// subscribed, so it is not trusted: nothing moved and nothing is downloaded.
    case listWithoutCompanionMod
    /// The run's list was read and acted on.
    case finished(StubRunOutcome)
}

/// What the cleanup after a stub run did, as Skyve's does.
public struct StubRunOutcome: Sendable, Equatable {
    /// What moved to the Trash, or `nil` when package cleanup is off.
    public var cleanup: CleanupOutcome?
    /// The subscribed items with no folder, which Skyve's cleanup downloads again.
    public var missingDownloads: [WorkshopID]
    /// The Steam commands that download them. The core only builds them; the app runs them
    /// with ``WorkshopSteamCommand/run(_:)``.
    public var downloads: [WorkshopSteamCommand]
}

extension Core {
    /// The command Skyve's Cleanup button runs: `steam_osx -applaunch 255710 -stub`, with none
    /// of the playset's launch options. The game starts only for the **Companion mod** to
    /// process the **Subscription queue** and write the items subscribed now to
    /// `SubscriptionList.txt`. The app runs it with ``launch(_:)`` when the player clicks; tests
    /// only build it.
    public func stubRunPlan(steamApp: URL) async -> LaunchPlan {
        if await processProbe.runningProcesses().isGameRunning { return .blocked(.gameRunning) }
        let executable = steamApp.appending(path: "Contents/MacOS/steam_osx")
        guard FileManager.default.fileExists(atPath: executable.path(percentEncoded: false)) else {
            return .blocked(.steamMissing(executable))
        }
        return .ready(LaunchCommand(
            executable: executable,
            arguments: ["-applaunch", SteamLibraries.gameAppID, "-stub"],
            workingDirectory: executable.deletingLastPathComponent(),
            playsetName: nil,
            unityProfiler: false,
            debugMono: false,
            fpsBooster: nil
        ))
    }

    /// Skyve's cleanup after the stub run that started at `startedAt`, once the **Companion
    /// mod** has written a fresh `SubscriptionList.txt`: the leftover Workshop folders move to
    /// `trash` through ``cleanUp(_:trash:)`` and its guards, unless `packageCleanup` is off
    /// (Skyve's DisablePackageCleanup), and the subscribed items with no folder are returned to
    /// download again.
    ///
    /// A list written before `startedAt`, or one that doesn't name the Companion mod, moves
    /// nothing. The moves wait for the game to quit: while it runs, this throws
    /// ``WriteFailure/gameRunning`` and the app asks again once it has quit.
    public func cleanUpAfterStubRun(startedAt: Date, packageCleanup: Bool, trash: some Trash) async throws(WriteFailure) -> StubRunCleanup {
        let list = roots.skyveFolder.appending(path: SubscriptionQueue.listFileName)
        guard let written = try? list.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              written >= startedAt
        else { return .waitingForList }
        guard SubscriptionQueue.subscribedInGame(in: roots.skyveFolder)?.contains(CompanionMod.workshopID) == true else {
            return .listWithoutCompanionMod
        }

        let preview = await cleanupPreview()
        var cleanup: CleanupOutcome?
        if packageCleanup {
            let leftovers = preview.leftoverFolders.map(\.url)
            cleanup = leftovers.isEmpty ? CleanupOutcome(moved: [], failed: []) : try await cleanUp(leftovers, trash: trash)
        }
        return .finished(StubRunOutcome(
            cleanup: cleanup,
            missingDownloads: preview.missingDownloads,
            downloads: WorkshopSteamCommand.redownload(preview.missingDownloads)
        ))
    }
}
