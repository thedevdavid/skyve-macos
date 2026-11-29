import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Cleanup and cache-reset previews")
struct CleanupTests {
    static let workshop = "Steam/steamapps/workshop/content/255710"
    static let subscriptionList = "GameData/Skyve/SubscriptionList.txt"
    static let transferFile = "GameData/Skyve/SubscriptionTransfer.xml"
    static let localAssets = "GameData/Addons/Assets"
    static let sampleBin = "\(workshop)/1330000000/Sample Asset 032.crp"

    func preview(_ copy: TemporaryFixtures) async -> CleanupPreview {
        await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).cleanupPreview()
    }

    // MARK: Leftover Workshop folders (Skyve's cleanup)

    @Test("lists nothing as leftover on the committed fixtures, where every folder is subscribed")
    func noLeftovers() async throws {
        let preview = await preview(try TemporaryFixtures())

        #expect(preview.leftoverFolders.isEmpty)
        #expect(preview.missingDownloads.isEmpty)
    }

    @Test("uses Steam's Workshop record when the Companion mod's subscription list is missing")
    func leftoverFromRecord() async throws {
        let copy = try TemporaryFixtures()
        try copy.remove(Self.subscriptionList)
        try copy.write("x", to: "\(Self.workshop)/1234567890/Old.crp")

        #expect(await preview(copy).leftoverFolders.map(\.workshopID) == [1234567890])
    }

    @Test("lists subscribed items with no folder for Skyve's cleanup and Download All alike, leaving out those the queue unsubscribes from")
    func notDownloaded() async throws {
        let copy = try TemporaryFixtures()
        let list = try copy.read(Self.subscriptionList)
        try copy.write(list + "\n1234567890\n1234567891", to: Self.subscriptionList)
        try copy.write("""
            <?xml version="1.0" encoding="utf-8"?>\r
            <SubscriptionTransfer>\r
              <UnsubscribingFrom>\r
                <unsignedLong>1234567891</unsignedLong>\r
              </UnsubscribingFrom>\r
            </SubscriptionTransfer>
            """, to: Self.transferFile)

        #expect(await preview(copy).missingDownloads == [1234567890])
        #expect(await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).workshopUpdates().notDownloaded == [1234567890])
    }

    @Test("keeps a folder that the Subscription queue subscribes to at the next game start")
    func queuedIsNotLeftover() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("x", to: "\(Self.workshop)/1234567890/New.crp")
        try copy.write("""
            <?xml version="1.0" encoding="utf-8"?>\r
            <SubscriptionTransfer xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">\r
              <SubscribeTo>\r
                <unsignedLong>1234567890</unsignedLong>\r
              </SubscribeTo>\r
            </SubscriptionTransfer>
            """, to: Self.transferFile)

        #expect(await preview(copy).leftoverFolders.isEmpty)
    }

    @Test("keeps a folder that Steam's Workshop record lists, though the Companion mod's last list leaves it out")
    func recordedIsNotLeftover() async throws {
        let copy = try TemporaryFixtures()
        let list = try copy.read(Self.subscriptionList)
        try copy.write(list.split(whereSeparator: \.isNewline).filter { $0 != "841000000" }.joined(separator: "\n"), to: Self.subscriptionList)

        #expect(await preview(copy).leftoverFolders.isEmpty)
    }

    // MARK: Moving to the Trash

    func writableCore(_ copy: TemporaryFixtures, probe: FakeProcessProbe = FakeProcessProbe(), appStorage: Bool = false) -> Core {
        var roots = copy.roots
        if appStorage { roots.appStorage = copy.url("AppStorage") }
        return Core.open(roots: roots, processProbe: probe, writePolicy: .allowing)
    }

    func exists(_ copy: TemporaryFixtures, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: copy.url(path).path(percentEncoded: false))
    }

    @Test("moves a leftover Workshop folder to the Trash and says where it went")
    func trashLeftoverFolder() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("x", to: "\(Self.workshop)/1234567890/Old.crp")
        let trash = try FakeTrash()
        let core = writableCore(copy)
        let preview = await core.cleanupPreview()
        #expect(preview.leftoverFolders.map(\.workshopID) == [1234567890])

        let outcome = try await core.cleanUp(preview.leftoverFolders.map(\.url), trash: trash)

        #expect(outcome.moved.map(\.original) == preview.leftoverFolders.map(\.url))
        #expect(outcome.failed.isEmpty)
        #expect(!exists(copy, "\(Self.workshop)/1234567890"))
        let inTrash = try #require(outcome.moved.first?.inTrash)
        #expect(FileManager.default.fileExists(atPath: inTrash.appending(path: "Old.crp").path(percentEncoded: false)))
    }

    @Test("moves only what the cleanup preview lists now, never a subscribed package's folder")
    func trashesOnlyListedItems() async throws {
        let copy = try TemporaryFixtures()
        let subscribed = copy.url("\(Self.workshop)/841000000")
        let outside = copy.url("Elsewhere/Keep.txt")
        try copy.write("keep", to: "Elsewhere/Keep.txt")
        let trash = try FakeTrash()
        let before = try FolderSnapshot(copy.folder)

        let outcome = try await writableCore(copy).cleanUp([subscribed, outside], trash: trash)

        #expect(outcome.moved.isEmpty)
        #expect(Set(outcome.failed.map(\.item)) == [subscribed, outside])
        #expect(trash.moved.isEmpty)
        #expect(try FolderSnapshot(copy.folder) == before)
    }

    @Test("moves a duplicate asset's extra copy, same name and content, to the Trash and keeps the Workshop copy")
    func trashDuplicateAsset() async throws {
        let copy = try TemporaryFixtures()
        try FileManager.default.createDirectory(at: copy.url("\(Self.localAssets)/Bins"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: copy.url(Self.sampleBin), to: copy.url("\(Self.localAssets)/Bins/Sample Asset 032.crp"))
        // Same name and size as a Workshop asset, different content: not a duplicate.
        try copy.write("same size!!", to: "\(Self.localAssets)/Other/Sample Asset 033.crp")
        let core = writableCore(copy)
        let duplicates = await core.cleanupPreview().duplicateAssets
        #expect(duplicates.map(\.fileName) == ["Sample Asset 032.crp"])
        let duplicate = try #require(duplicates.first)

        let outcome = try await core.cleanUp(duplicate.removable + [duplicate.kept], trash: try FakeTrash())

        #expect(outcome.moved.map(\.original) == duplicate.removable)
        #expect(outcome.failed.map(\.item) == [duplicate.kept])
        #expect(!exists(copy, "\(Self.localAssets)/Bins/Sample Asset 032.crp"))
        #expect(exists(copy, Self.sampleBin))
    }

    @Test("a cache reset moves the Companion mod's and this app's caches to the Trash, never Wine Skyve's")
    func resetCaches() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("{}", to: "AppStorage/Steam/PublishedFileDetails.json")
        let core = writableCore(copy, appStorage: true)
        let caches = await core.cleanupPreview().caches
        let wineSkyve = caches.filter { $0.owner == .wineSkyve }.map(\.url)
        #expect(!wineSkyve.isEmpty)

        let outcome = try await core.cleanUp(caches.map(\.url), trash: try FakeTrash())

        #expect(Set(outcome.moved.map(\.original.lastPathComponent)) == ["AssetInfoCache.xml", "PublishedFileDetails.json"])
        #expect(Set(outcome.failed.map(\.item)) == Set(wineSkyve))
        #expect(wineSkyve.allSatisfy { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) })
    }

    @Test("moves nothing, and says why, in the app, where the write gate is closed")
    func closedGateTrashesNothing() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("x", to: "\(Self.workshop)/1234567890/Old.crp")
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe())
        let items = await core.cleanupPreview().leftoverFolders.map(\.url)
        let trash = try FakeTrash()
        let before = try FolderSnapshot(copy.folder)

        await #expect(throws: WriteFailure.refused(.readOnlyModeOn)) { try await core.cleanUp(items, trash: trash) }
        #expect(trash.moved.isEmpty)
        #expect(try FolderSnapshot(copy.folder) == before)
    }

    @Test("moves nothing while Skyve.exe or the game runs")
    func nothingWhileRunning() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("x", to: "\(Self.workshop)/1234567890/Old.crp")
        let items = await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).cleanupPreview().leftoverFolders.map(\.url)
        let trash = try FakeTrash()

        await #expect(throws: WriteFailure.refused(.skyveRunning)) {
            try await writableCore(copy, probe: FakeProcessProbe(skyveRunning: true)).cleanUp(items, trash: trash)
        }
        await #expect(throws: WriteFailure.gameRunning) {
            try await writableCore(copy, probe: FakeProcessProbe(gameRunning: true)).cleanUp(items, trash: trash)
        }
        #expect(trash.moved.isEmpty)
    }

    @Test("stops moving when the game starts part way, and lists what it left")
    func gameStartsPartWay() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("x", to: "\(Self.workshop)/1234567890/Old.crp")
        try copy.write("y", to: "\(Self.workshop)/1234567891/Old.crp")
        let probe = FakeProcessProbe()
        let core = writableCore(copy, probe: probe)
        let items = await core.cleanupPreview().leftoverFolders.map(\.url)
        #expect(items.count == 2)
        // The cleanup's own check and the first move's check see no game.
        probe.start(game: true, afterReads: 2)

        let outcome = try await core.cleanUp(items, trash: try FakeTrash())

        #expect(outcome.moved.map(\.original) == [items[0]])
        #expect(outcome.failed.map(\.item) == [items[1]])
        #expect(outcome.failed.first?.reason == WriteFailure.gameRunning.message)
    }

    // MARK: After a stub run (Skyve's Cleanup button)

    /// A copy with a leftover folder (1234567890) and a subscribed item with no folder
    /// (1234567891), whose Companion mod list was written at `written`.
    func stubRunCopy(listWritten written: Date, namingCompanionMod: Bool = true) throws -> TemporaryFixtures {
        let copy = try TemporaryFixtures()
        try copy.write("x", to: "\(Self.workshop)/1234567890/Old.crp")
        var lines = try copy.read(Self.subscriptionList).split(whereSeparator: \.isNewline).map(String.init)
        if !namingCompanionMod { lines.removeAll { $0 == "2881031511" } }
        try copy.write((lines + ["1234567891"]).joined(separator: "\n"), to: Self.subscriptionList)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: copy.url(Self.subscriptionList).path(percentEncoded: false))
        return copy
    }

    @Test("Skyve's cleanup starts the game with -applaunch 255710 -stub only, none of the playset's options")
    func stubRunCommand() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("", to: "Applications/Steam.app/Contents/MacOS/steam_osx")
        let steamApp = copy.url("Applications/Steam.app")

        let plan = await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).stubRunPlan(steamApp: steamApp)

        guard case .ready(let command) = plan else {
            Issue.record("expected a command, got \(plan)")
            return
        }
        #expect(command.executable == steamApp.appending(path: "Contents/MacOS/steam_osx"))
        #expect(command.arguments == ["-applaunch", "255710", "-stub"])
        #expect(!command.unityProfiler && !command.debugMono)
        #expect(await Core.open(roots: copy.roots, processProbe: FakeProcessProbe(gameRunning: true)).stubRunPlan(steamApp: steamApp) == .blocked(.gameRunning))
    }

    @Test("after a stub run, moves the folders the Companion mod's fresh list leaves out to the Trash and downloads the subscribed items with no folder, as Skyve's cleanup does")
    func stubRunCleansUp() async throws {
        let startedAt = Date.now.addingTimeInterval(-60)
        let copy = try stubRunCopy(listWritten: startedAt.addingTimeInterval(10))
        let trash = try FakeTrash()

        let result = try await writableCore(copy).cleanUpAfterStubRun(startedAt: startedAt, packageCleanup: true, trash: trash)

        guard case .finished(let outcome) = result else {
            Issue.record("expected a finished cleanup, got \(result)")
            return
        }
        #expect(outcome.cleanup?.moved.map(\.original.lastPathComponent) == ["1234567890"])
        #expect(outcome.cleanup?.failed.isEmpty == true)
        #expect(!exists(copy, "\(Self.workshop)/1234567890"))
        #expect(outcome.missingDownloads == [1234567891])
        #expect(outcome.downloads == WorkshopSteamCommand.redownload([1234567891]))
    }

    enum StubRunGuard: CaseIterable {
        case listOlderThanRun, packageCleanupOff, listWithoutCompanionMod
    }

    @Test("after a stub run, moves nothing for a list older than the run, with package cleanup off, or for a list that doesn't name the Companion mod", arguments: StubRunGuard.allCases)
    func stubRunMovesNothing(_ rule: StubRunGuard) async throws {
        let startedAt = Date.now.addingTimeInterval(-60)
        let copy = try stubRunCopy(
            listWritten: startedAt.addingTimeInterval(rule == .listOlderThanRun ? -10 : 10),
            namingCompanionMod: rule != .listWithoutCompanionMod
        )
        let trash = try FakeTrash()

        let result = try await writableCore(copy).cleanUpAfterStubRun(startedAt: startedAt, packageCleanup: rule != .packageCleanupOff, trash: trash)

        switch rule {
        case .listOlderThanRun:
            #expect(result == .waitingForList)
        case .listWithoutCompanionMod:
            #expect(result == .listWithoutCompanionMod)
        case .packageCleanupOff:
            // Skyve's DisablePackageCleanup moves nothing; the missing items still download.
            guard case .finished(let outcome) = result else {
                Issue.record("expected a finished cleanup, got \(result)")
                return
            }
            #expect(outcome.cleanup == nil)
            #expect(outcome.missingDownloads == [1234567891])
        }
        #expect(trash.moved.isEmpty)
        #expect(exists(copy, "\(Self.workshop)/1234567890/Old.crp"))
    }

    // MARK: Assets (this app's own rules)

    @Test("never offers a Workshop copy of a duplicate asset, since its item would break")
    func workshopDuplicatesStay() async throws {
        let copy = try TemporaryFixtures()
        try FileManager.default.copyItem(at: copy.url(Self.sampleBin), to: copy.url("\(Self.workshop)/3520000000/Sample Asset 032.crp"))

        #expect(await preview(copy).duplicateAssets.isEmpty)
    }

    @Test("keeps a local asset that a playset includes, matched by the path the game names it by")
    func usedLocalAsset() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("used", to: "\(Self.localAssets)/Used/Used.crp")
        try copy.write("unused", to: "\(Self.localAssets)/Unused/Unused.crp")
        let playset = "GameData/Skyve/Profiles/Yo.json"
        try copy.write(
            try copy.read(playset).replacing(#""Assets": ["#, with: #""Assets": [{"RelativePath": "%LOCALAPPDATA%/Addons/Assets/Used/Used.crp", "SteamId": 0}, "#, maxReplacements: 1),
            to: playset
        )

        #expect(await preview(copy).unusedLocalAssets.map(\.url.lastPathComponent) == ["Unused.crp"])
    }

    @Test("calls no local asset unused when there are no playsets")
    func noPlaysets() async throws {
        let copy = try TemporaryFixtures()
        try copy.remove("GameData/Skyve/Profiles")
        try copy.write("unused", to: "\(Self.localAssets)/Unused/Unused.crp")

        #expect(await preview(copy).unusedLocalAssets.isEmpty)
    }

    // MARK: Caches
}
