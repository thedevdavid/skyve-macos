import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Workshop")
struct WorkshopTests {
    static let workshop = "Steam/steamapps/workshop/content/255710"
    static let record = "Steam/steamapps/workshop/appworkshop_255710.acf"
    static let transferFile = "GameData/Skyve/SubscriptionTransfer.xml"
    /// Trade Sample Manager, one of the two items in the Skyve-under-Wine report.
    static let transferMod: WorkshopID = 2810000000
    static let transferModManifest = "1000000000000000008"
    /// Its `time_updated` in the recorded item details.
    static let transferModServerTime = Date(timeIntervalSince1970: 1795571021)
    static let installed: [WorkshopID] = [841000000, 1330000000, 2040656402, 2041457644, 2060000000, 2102000000, 2810000000, 2881031511, 3520000000]

    /// The app's storage folder for these tests, outside every root.
    let appStorage = FileManager.default.temporaryDirectory.appending(path: "skyve-storage-\(UUID().uuidString)", directoryHint: .isDirectory)
    var detailsFile: URL { appStorage.appending(path: "Steam/PublishedFileDetails.json") }

    /// `copy`'s roots with this test's app storage folder.
    func roots(_ copy: TemporaryFixtures) -> Roots {
        var roots = copy.roots
        roots.appStorage = appStorage
        return roots
    }

    // MARK: Out of date, from Steam's Workshop record

    @Test("shows a package as out of date when Steam's record holds a newer manifest than the downloaded one")
    func newerManifestIsOutOfDate() async throws {
        let copy = try TemporaryFixtures()
        try Self.waitingUpdate(for: Self.transferMod, in: copy)

        let updates = await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).workshopUpdates()

        #expect(updates.outOfDate.map(\.id) == [Self.transferMod])
        #expect(updates.outOfDatePackage(Self.transferMod)?.reasons == [.newerManifest])
    }

    // MARK: The Skyve-under-Wine duplicate

    /// Skyve under Wine looked an updated package up by a path spelled `255710//<id>`, found
    /// nothing, and added a second entry beside the stale one, so the item stayed out of date
    /// after Steam had downloaded it. Here a package is its Workshop id, so an update refreshes
    /// it in place.
    @Test("a package Steam has updated is current again, listed once, with no duplicate entry")
    func updateRefreshesInPlace() async throws {
        let copy = try TemporaryFixtures()
        try Self.waitingUpdate(for: Self.transferMod, in: copy)
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe())
        #expect(await core.workshopUpdates().outOfDatePackage(Self.transferMod) != nil)

        let reported = try await firstElement(of: core.changes(), touching: { try Self.steamDownloadsUpdate(for: Self.transferMod, in: copy) }) {
            $0.contains(.workshopRecord) || $0.contains(.workshopPackage(Self.transferMod))
        }
        #expect(reported != nil, "the change stream never reported the update")

        let updates = await core.workshopUpdates()
        #expect(updates.outOfDate.isEmpty)
        let library = await core.library()
        #expect(library.packages.filter { $0.id == .workshop(Self.transferMod) }.count == 1)
        #expect(library.packages.count { $0.source == .workshop } == Self.installed.count)
    }

    @Test(
        "lists each Workshop package once however the Workshop folder's path is spelled",
        arguments: ["content//255710", "content/255710/", "content//255710//"]
    )
    func spelledPathsGiveOneEntry(spelling: String) async throws {
        let copy = try TemporaryFixtures()
        try Self.waitingUpdate(for: Self.transferMod, in: copy)
        var roots = copy.roots
        roots.workshop = URL(filePath: copy.url("Steam/steamapps/workshop").path(percentEncoded: false) + "/" + spelling)
        let core = Core.open(roots: roots, processProbe: FakeProcessProbe())

        let updates = await core.workshopUpdates()
        #expect(updates.outOfDate.map(\.id) == [Self.transferMod])

        try Self.steamDownloadsUpdate(for: Self.transferMod, in: copy)
        #expect(await core.workshopUpdates().outOfDate.isEmpty)
        let library = await core.library()
        #expect(library.packages.map(\.id).filter { Self.installed.map(Package.ID.workshop).contains($0) } == Self.installed.map(Package.ID.workshop))
        #expect(library.packages.count { $0.source == .workshop } == Self.installed.count)
    }

    // MARK: Out of date, from Steam's public item details

    /// The fixture folders hold placeholder files, far smaller than Steam's recorded
    /// `file_size`, so every package whose files are newer than its Workshop update reads as
    /// partially downloaded.
    @Test("shows a package as out of date when Steam says it was updated after its newest local file, or holds more bytes than its folder")
    func serverCheck() async throws {
        let copy = try TemporaryFixtures()
        try Self.setFileDates(of: Self.installed, in: copy, to: Self.transferModServerTime.addingTimeInterval(3600))
        let older = Self.transferModServerTime.addingTimeInterval(-3600)
        try Self.setFileDates(of: [Self.transferMod], in: copy, to: older)
        let core = Core.open(roots: roots(copy), processProbe: FakeProcessProbe())

        let updates = try await core.refreshWorkshopUpdates(using: RecordedSteamWebAPI())

        #expect(updates.outOfDate.map(\.id) == Self.installed)
        let transferMod = try #require(updates.outOfDatePackage(Self.transferMod))
        #expect(transferMod.title == "Trade Sample Manager v3.1.41")
        #expect(transferMod.reasons == [.updatedOnServer(serverUpdated: Self.transferModServerTime, newestLocalFile: older)])
        // Harmony: 3924948 bytes on the Workshop, 3138 in the fixture folder.
        #expect(updates.outOfDatePackage(2040656402)?.reasons == [.partiallyDownloaded(serverSize: 3924948, localSize: 3138)])
        #expect(updates.serverCheckedAt != nil)
    }

    /// Trade Sample Manager's placeholder files in the fixture folder, in bytes.
    static let transferModLocalSize: Int64 = 3771
    static let localFilesDate = Date(timeIntervalSince1970: 1_700_000_000)

    /// What Steam's item details say about Trade Sample Manager, and why it is then out of date.
    struct DetailsCase: Sendable, CustomTestStringConvertible {
        var name: String
        var result = 1
        var serverSize = WorkshopTests.transferModLocalSize
        var updatedAfterLocalFiles = false
        var newerManifest = false
        var reasons: [OutOfDateReason]?

        var testDescription: String { name }
    }

    @Test(
        "judges size and removal from Steam's item details as Skyve does",
        arguments: [
            DetailsCase(
                name: "more bytes on the Workshop: partially downloaded",
                serverSize: transferModLocalSize + 1,
                reasons: [.partiallyDownloaded(serverSize: transferModLocalSize + 1, localSize: transferModLocalSize)]
            ),
            DetailsCase(name: "as many bytes: current"),
            DetailsCase(name: "no size on the Workshop: current", serverSize: 0),
            DetailsCase(
                name: "updated after the local files: only that reason",
                serverSize: transferModLocalSize + 1,
                updatedAfterLocalFiles: true,
                reasons: [.updatedOnServer(serverUpdated: localFilesDate.addingTimeInterval(3600), newestLocalFile: localFilesDate)]
            ),
            DetailsCase(name: "a newer manifest in Steam's record: only that reason", serverSize: transferModLocalSize + 1, newerManifest: true, reasons: [.newerManifest]),
            DetailsCase(name: "gone from the Workshop (result 9): removed, over a newer manifest", result: 9, newerManifest: true, reasons: [.removedFromWorkshop]),
            DetailsCase(name: "banned (result 17): not removed", result: 17),
        ]
    )
    func sizeAndRemoval(_ check: DetailsCase) async throws {
        let copy = try TemporaryFixtures()
        try Self.setFileDates(of: Self.installed, in: copy, to: Self.localFilesDate)
        if check.newerManifest { try Self.waitingUpdate(for: Self.transferMod, in: copy) }
        let steam = DetailsSteamAPI(
            result: check.result,
            timeUpdated: Self.localFilesDate.addingTimeInterval(check.updatedAfterLocalFiles ? 3600 : -3600),
            fileSize: check.serverSize
        )

        let updates = try await Core.open(roots: roots(copy), processProbe: FakeProcessProbe()).refreshWorkshopUpdates(using: steam)

        let package = updates.outOfDatePackage(Self.transferMod)
        #expect(package?.reasons == check.reasons)
        #expect(package.map(\.canRedownload) == check.reasons.map { _ in check.result == 1 })
    }

    @Test("asks Steam once about every installed Workshop package, with no key and no user id")
    func serverRequest() async throws {
        let copy = try TemporaryFixtures()
        let steam = RecordedSteamWebAPI()

        _ = try await Core.open(roots: roots(copy), processProbe: FakeProcessProbe()).refreshWorkshopUpdates(using: steam)

        let request = try #require(steam.requests.only)
        #expect(request.url.absoluteString == "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")
        let expected = [URLQueryItem(name: "itemcount", value: "9")]
            + Self.installed.enumerated().map { URLQueryItem(name: "publishedfileids[\($0.offset)]", value: $0.element.description) }
        #expect(request.form == expected)
        #expect(!request.form.contains { $0.name.lowercased().contains("key") })
    }

    @Test("writes the item details only to the app's own storage, never under the roots")
    func refreshWritesNothingUnderRoots() async throws {
        let copy = try TemporaryFixtures()
        let before = try Self.snapshot(of: copy.folder)

        _ = try await Core.open(roots: roots(copy), processProbe: FakeProcessProbe()).refreshWorkshopUpdates(using: RecordedSteamWebAPI())

        #expect(try Self.snapshot(of: copy.folder) == before)
        #expect(FileManager.default.fileExists(atPath: detailsFile.path(percentEncoded: false)))
    }

    // MARK: Subscription queue

    /// The core on `copy` with writes allowed, as only tests open it.
    func writableCore(_ copy: TemporaryFixtures, probe: FakeProcessProbe = FakeProcessProbe()) -> Core {
        Core.open(roots: copy.roots, processProbe: probe, writePolicy: .allowing)
    }

    @Test("subscribing merges the item into the queue Skyve left, keeping every entry already queued")
    func subscribeMergesQueue() async throws {
        let copy = try TemporaryFixtures()
        try copy.write(Self.transfer(subscribe: [3830000000], unsubscribe: [841000000]), to: Self.transferFile)

        let outcome = try await writableCore(copy).changeSubscriptionQueue(.subscribe([1111111111]))

        let queue = await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).workshopUpdates().queue
        #expect(queue.subscribing == [3830000000, 1111111111])
        #expect(queue.unsubscribing == [841000000])
        #expect(outcome.queue == queue)
        #expect(queue.change(of: 1111111111) == .subscribes)
        #expect(queue.change(of: 841000000) == .unsubscribes)
        #expect(queue.change(of: 2810000000) == nil)
    }

    @Test("queues the first item into a new SubscriptionTransfer.xml")
    func firstItemCreatesQueue() async throws {
        let copy = try TemporaryFixtures()

        _ = try await writableCore(copy).changeSubscriptionQueue(.unsubscribe([841000000]))

        #expect(try copy.read(Self.transferFile) == Self.transfer(subscribe: nil, unsubscribe: [841000000]))
    }

    @Test("moves an item's folder to the Trash at once only while the queue unsubscribes from it, never a required mod's")
    func trashUnsubscribing() async throws {
        let copy = try TemporaryFixtures()
        try copy.write(Self.transfer(subscribe: nil, unsubscribe: [841000000, 2040656402]), to: Self.transferFile)
        let trash = try FakeTrash()

        let outcome = try await writableCore(copy).moveUnsubscribingToTrash([841000000, 2040656402, 1330000000, 1234567890], trash: trash)

        #expect(outcome.moved.map(\.original.lastPathComponent) == ["841000000"])
        #expect(Set(outcome.failed.map(\.item.lastPathComponent)) == ["2040656402", "1330000000"])
        #expect(trash.moved.map(\.lastPathComponent) == ["841000000"])
        for kept in ["2040656402", "1330000000"] {
            #expect(FileManager.default.fileExists(atPath: copy.url("\(Self.workshop)/\(kept)").path(percentEncoded: false)))
        }
    }

    @Test("a queue change that changes nothing leaves the SubscriptionTransfer.xml Skyve left untouched")
    func noOpChangeLeavesQueueUntouched() async throws {
        let copy = try TemporaryFixtures()
        let skyves = Self.transfer(subscribe: [1111111111], unsubscribe: [841000000])
        try copy.write(skyves, to: Self.transferFile)
        let file = copy.url(Self.transferFile)
        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path(percentEncoded: false))
        let core = writableCore(copy)

        for change in [SubscriptionQueueChange.subscribe([]), .unsubscribe([0])] {
            #expect(try await core.changeSubscriptionQueue(change).write == .unchanged, "\(change)")
        }
        #expect(try await core.changeSubscriptionQueue(.subscribe([1111111111]), keepingQueued: true).write == .unchanged)

        #expect(try copy.read(Self.transferFile) == skyves)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.modificationDate] as? Date == old)
    }

    @Test("deletes SubscriptionTransfer.xml when its last queued item is taken out, as Skyve does")
    func lastItemOutDeletesQueue() async throws {
        let copy = try TemporaryFixtures()
        try copy.write(Self.transfer(subscribe: [3830000000], unsubscribe: nil), to: Self.transferFile)

        let outcome = try await writableCore(copy).changeSubscriptionQueue(.subscribe([3830000000]))

        #expect(outcome.write == .deleted)
        #expect(outcome.queue.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: copy.url(Self.transferFile).path(percentEncoded: false)))
    }

    /// Each case: the queue Skyve left, the change, and the queue as written, or `nil` when
    /// the file is deleted.
    @Test(
        "asking again for a change already queued takes the item back out of that list, as Skyve toggles it",
        arguments: [
            (([1111111111, 3830000000], [841000000]), SubscriptionQueueChange.subscribe([1111111111, 1111111111]), ([3830000000], [841000000])),
            (([3830000000], [841000000]), .unsubscribe([841000000]), ([3830000000], [])),
            (([3830000000], nil), .subscribe([3830000000, 2222222222]), ([2222222222], nil)),
            (([], [841000000]), .unsubscribe([841000000]), nil),
        ] as [(([UInt64]?, [UInt64]?), SubscriptionQueueChange, ([UInt64]?, [UInt64]?)?)]
    )
    func askingAgainTogglesOut(before: ([UInt64]?, [UInt64]?), change: SubscriptionQueueChange, after: ([UInt64]?, [UInt64]?)?) async throws {
        let copy = try TemporaryFixtures()
        try copy.write(Self.transfer(subscribe: before.0, unsubscribe: before.1), to: Self.transferFile)

        let outcome = try await writableCore(copy).changeSubscriptionQueue(change)

        if let after {
            #expect(try copy.read(Self.transferFile) == Self.transfer(subscribe: after.0, unsubscribe: after.1))
        } else {
            #expect(outcome.write == .deleted)
            #expect(!FileManager.default.fileExists(atPath: copy.url(Self.transferFile).path(percentEncoded: false)))
        }
        #expect(outcome.downloads.isEmpty == !change.ids.contains(2222222222))
    }

    @Test("an item the Companion mod has processed reads as waiting for Steam, across restarts, until Steam downloads or removes it")
    func processedQueueWaitsForSteam() async throws {
        let copy = try TemporaryFixtures()
        let roots = roots(copy)
        let core = Core.open(roots: roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        _ = try await core.changeSubscriptionQueue(.subscribe([1111111111, 2222222222]))
        _ = try await core.changeSubscriptionQueue(.unsubscribe([841000000]))
        // Taken back out before the game ran, so never waits.
        _ = try await core.changeSubscriptionQueue(.subscribe([2222222222]))
        #expect(core.subscriptionQueue().processedSubscribing.isEmpty)

        // The Companion mod processes the queue and deletes the file.
        try copy.remove(Self.transferFile)
        let reopened = Core.open(roots: roots, processProbe: FakeProcessProbe())
        let waiting = reopened.subscriptionQueue()
        #expect(waiting.isEmpty)
        #expect(waiting.processedSubscribing == [1111111111])
        #expect(waiting.processedUnsubscribing == [841000000])
        #expect(waiting.processedChange(of: 841000000) == .unsubscribes)

        // Steam downloads one and removes the other.
        try FileManager.default.createDirectory(at: copy.url("\(Self.workshop)/1111111111"), withIntermediateDirectories: true)
        try copy.remove("\(Self.workshop)/841000000")
        let done = reopened.subscriptionQueue()
        #expect(done.processedSubscribing.isEmpty && done.processedUnsubscribing.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: appStorage.appending(path: "Workshop/WrittenQueue.json").path(percentEncoded: false)))
    }

    @Test("unsubscribing from an item queued to subscribe takes it out of the subscribe list")
    func unsubscribeCancelsQueuedSubscribe() async throws {
        let copy = try TemporaryFixtures()
        try copy.write(Self.transfer(subscribe: [1111111111, 3830000000], unsubscribe: nil), to: Self.transferFile)

        let outcome = try await writableCore(copy).changeSubscriptionQueue(.unsubscribe([1111111111]))

        #expect(outcome.queue.subscribing == [3830000000])
        #expect(outcome.queue.unsubscribing == [1111111111])
    }

    @Test("never replaces a SubscriptionTransfer.xml it can't read")
    func unreadableQueue() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("<SubscriptionTransfer><SubscribeTo><unsignedLong>x", to: Self.transferFile)
        let core = writableCore(copy)
        let before = try FolderSnapshot(copy.folder)

        guard case .refused = await core.subscriptionQueuePreview(.subscribe([1111111111])).write else {
            Issue.record("expected the preview to refuse")
            return
        }
        await #expect(throws: SubscriptionQueueFailure.self) { try await core.changeSubscriptionQueue(.subscribe([1111111111])) }
        #expect(try FolderSnapshot(copy.folder) == before)
        #expect(await core.workshopUpdates().queue.problem != nil)
    }

    @Test("changes nothing, and says why, while the write gate is closed", arguments: [
        (WritePolicy.refusing, false, ReadOnlyReason.readOnlyModeOn),
        (.allowing, true, .skyveRunning),
    ])
    func closedGateWritesNothing(policy: WritePolicy, skyveRunning: Bool, reason: ReadOnlyReason) async throws {
        let copy = try TemporaryFixtures()
        try copy.write(Self.transfer(subscribe: [3830000000], unsubscribe: nil), to: Self.transferFile)
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(skyveRunning: skyveRunning), writePolicy: policy)
        let before = try FolderSnapshot(copy.folder)

        #expect(await core.subscriptionQueuePreview(.subscribe([1111111111])).readOnlyReason == reason)
        for change in [SubscriptionQueueChange.subscribe([1111111111]), .unsubscribe([841000000]), .subscribe([3830000000])] {
            await #expect(throws: SubscriptionQueueFailure.write(.refused(reason))) {
                try await core.changeSubscriptionQueue(change)
            }
        }
        #expect(try FolderSnapshot(copy.folder) == before)
    }

    @Test("queues while the game runs, since the Companion mod reads the queue as the game runs")
    func queueWhileGameRuns() async throws {
        let copy = try TemporaryFixtures()

        _ = try await writableCore(copy, probe: FakeProcessProbe(gameRunning: true)).changeSubscriptionQueue(.subscribe([1111111111]))

        #expect(await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).workshopUpdates().queue.subscribing == [1111111111])
    }

    @Test("never queues Skyve's Companion mod to unsubscribe, since it is what processes the queue")
    func companionModStaysSubscribed() async throws {
        let copy = try TemporaryFixtures()
        let core = writableCore(copy)
        let before = try FolderSnapshot(copy.folder)

        await #expect(throws: SubscriptionQueueFailure.companionModStaysSubscribed) {
            try await core.changeSubscriptionQueue(.unsubscribe([841000000, 2881031511]))
        }
        guard case .refused = await core.subscriptionQueuePreview(.unsubscribe([2881031511])).write else {
            Issue.record("expected the preview to refuse")
            return
        }
        #expect(try FolderSnapshot(copy.folder) == before)
    }

    /// In the fixtures' Compatibility snapshot, 10001 is blacklisted and 2360000000 (a Harmony
    /// re-upload, not installed) is deprecated at Skyve's Switch level (90).
    @Test("Subscribe All queues only what isn't installed or queued and the Compatibility report doesn't flag at Skyve's Unsubscribe level; Unsubscribe All keeps the Required mods")
    func bulkSubscription() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.copy.write(Self.transfer(subscribe: [3830000000], unsubscribe: [2102000000]), to: Self.transferFile)
        let core = Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)

        // Planted reviews: deprecated at Skyve's Switch level with its successor (Harmony) in
        // use, Broken (80 in the shipped Skyve), and BrokenFromPatch (70, below the skip level).
        try Self.plantReviews([
            ["SteamId": 3000000001, "Stability": 1, "Statuses": [["Type": 1, "Action": 6, "Packages": [2040656402], "Notification": 90]]],
            ["SteamId": 3000000002, "Stability": 4],
            ["SteamId": 3000000003, "Stability": 5],
        ], in: fixtures.copy)

        let subscribe = await core.subscribeAll([1111111111, 841000000, 10001, 0, 2360000000, 3830000000, 1111111111, 3000000001, 3000000002, 3000000003])
        #expect(subscribe.change == .subscribe([1111111111, 3000000003]))
        #expect(subscribe.skipped.map(\.id) == [841000000, 10001, 2360000000, 3830000000, 3000000001, 3000000002])
        let reasons = subscribe.skipped.map { skipped in
            if case .shouldNotBeSubscribed = skipped.reason { "flagged" } else { "\(skipped.reason)" }
        }
        #expect(reasons == ["installed", "flagged", "flagged", "queued", "flagged", "flagged"])
        #expect(!subscribe.withoutSnapshot)
        _ = try await core.changeSubscriptionQueue(subscribe.change, keepingQueued: true)

        let unsubscribe = await core.unsubscribeAll([2881031511, 841000000, 2102000000, 2040656402])
        #expect(unsubscribe.change == .unsubscribe([841000000]))
        #expect(unsubscribe.skipped.map(\.reason) == [.required, .queued, .required])
        _ = try await core.changeSubscriptionQueue(unsubscribe.change, keepingQueued: true)

        #expect(try fixtures.copy.read(Self.transferFile) == Self.transfer(subscribe: [3830000000, 1111111111, 3000000003], unsubscribe: [2102000000, 841000000]))
    }

    /// The inputs are shaped like the user's own files: Loading Screen Mod's report lines and
    /// BOB's config elements, and Steam's collection response.
    @Test(
        "reads the Workshop ids each of Skyve's list sources names, dropping blacklisted and removed items where Skyve does",
        arguments: [
            ListCase.clipboard, .textFile, .bobConfig, .missingAssets, .unusedAssets, .collection, .collectionID,
        ]
    )
    func idLists(_ listCase: ListCase) async throws {
        let fixtures = try ImportedFixtures.imported()
        try Self.plantBlacklisted(3000000009, in: fixtures.copy)
        let core = fixtures.core
        let steam = ListSteamAPI(removed: [3000000008])

        let list = try await core.workshopIDList(listCase.source(in: fixtures.copy), using: steam)

        #expect(list.ids == listCase.expected)
        #expect(list.dropped == listCase.dropped)
        if listCase.expected.contains(841000000) {
            let mapMod = try #require(list.items.first { $0.id == 841000000 })
            #expect(mapMod.isInstalled && mapMod.title == "Title 841000000")
        }
        #expect(list.items.filter { $0.id != 841000000 }.allSatisfy { !$0.isInstalled })
        #expect(list.detailsProblem == nil)
    }

    enum ListCase: String, CaseIterable, CustomTestStringConvertible {
        case clipboard, textFile, bobConfig, missingAssets, unusedAssets, collection, collectionID

        var testDescription: String { rawValue }

        /// Report lines as Loading Screen Mod writes them: one link per line, the first one counts.
        static let report = """
            <div class="my"><div class="mi"><a data-lomtag="missingreq" target="_blank" href="https://steamcommunity.com/sharedfiles/filedetails/?id=3000000001">Planter</a></div><div class="bx">Used by:<br><a data-lomtag="missingreqs" target="_blank" href="https://steamcommunity.com/sharedfiles/filedetails/?id=3000000002">Road</a></div></div>\r
            <div><a data-lomtag="unused" target="_blank" href="https://steamcommunity.com/sharedfiles/filedetails/?id=841000000">Map View</a></div>\r
            <div><a data-lomtag="unused" target="_blank" href="https://steamcommunity.com/sharedfiles/filedetails/?id=841000000">Map View (Mirrored)</a></div>\r
            <div><a data-lomtag="missing" target="_blank" href="https://steamcommunity.com/sharedfiles/filedetails/?id=3000000008">Removed</a></div>\r
            <div><a data-lomtag="used" target="_blank" href="https://steamcommunity.com/sharedfiles/filedetails/?id=3000000003">Used</a></div>
            """

        func source(in copy: TemporaryFixtures) throws -> WorkshopIDSource {
            switch self {
            case .clipboard:
                return .clipboard("841000000, https://steamcommunity.com/sharedfiles/filedetails/?id=3000000001 1234567 3000000008 3000000009 841000000")
            case .textFile:
                try copy.write("3000000001\n3000000009\n841000000\n", to: "List.txt")
                return .textFile(copy.url("List.txt"))
            case .bobConfig:
                try copy.write("""
                    <?xml version="1.0" encoding="utf-8"?>
                    <BOBConfig version="1">
                      <addedNetworkProps>
                        <addedNetworkProp>
                          <network>3000000001.R2USA GrWo 2x2_Data</network>
                          <replacement prefab="841000000.Tree_Data" />
                          <network>3000000001.R2USA GrWo 2x2_Data</network>
                          <network>Highway</network>
                        </addedNetworkProp>
                      </addedNetworkProps>
                    </BOBConfig>
                    """, to: "BOB-config.xml")
                return .bobConfig(copy.url("BOB-config.xml"))
            case .missingAssets, .unusedAssets:
                try copy.write(Self.report, to: "Report.htm")
                return self == .missingAssets ? .missingAssetsReport(copy.url("Report.htm")) : .unusedAssetsReport(copy.url("Report.htm"))
            case .collection:
                return .collection(link: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(ListSteamAPI.collectionID)")
            case .collectionID:
                return .collection(link: " \(ListSteamAPI.collectionID)\n")
            }
        }

        var expected: [WorkshopID] {
            switch self {
            case .clipboard: [841000000, 3000000001]
            case .textFile: [3000000001, 841000000]
            case .bobConfig: [3000000001, 841000000]
            case .missingAssets: [3000000001, 3000000008]
            case .unusedAssets: [841000000]
            case .collection, .collectionID: [3000000001, 841000000, 3000000008, 3000000009]
            }
        }

        var dropped: [WorkshopID] {
            switch self {
            case .clipboard: [3000000008, 3000000009]
            case .textFile: [3000000009]
            default: []
            }
        }
    }

    @Test("rejects a file that isn't a Loading Screen Mod assets report, and finds the report folder in this Mac's game data as Skyve does")
    func assetsReportFile() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.copy.write("<html><a href=\"x\">3000000001</a></html>", to: "Other.htm")
        await #expect(throws: WorkshopIDListError.notAnAssetsReport) {
            try await fixtures.core.workshopIDList(.missingAssetsReport(fixtures.copy.url("Other.htm")), using: ListSteamAPI(removed: []))
        }
        try fixtures.copy.write(
            #"<?xml version="1.0" encoding="utf-8"?><LoadingScreenModRevisited><reportDir>C:\Users\crossover\AppData\Local\Colossal Order\Cities_Skylines\Report\LoadingScreenMod</reportDir></LoadingScreenModRevisited>"#,
            to: "GameData/LoadingScreenModRevisited.xml"
        )
        #expect(fixtures.core.loadingScreenReportFolder()?.standardizedFileURL == fixtures.roots.gameData.appending(path: "Report/LoadingScreenMod/").standardizedFileURL)
    }

    /// The golden: Wine Skyve's `SubscriptionTransfer.xml` after the user unsubscribed from
    /// 2710000000 with no earlier file, which the in-game queue test then saw the **Companion
    /// mod** process.
    @Test("queues an unsubscribe in the same bytes as Wine Skyve")
    func queueBytesMatchSkyve() async throws {
        let run = try GoldenRun(before: "22-after-apply-yo")
        _ = try await run.core().changeSubscriptionQueue(.unsubscribe([2710000000]))
        let skyve = try #require(GoldenRun.files(of: "22-unsubscribe-queued")["Skyve/SubscriptionTransfer.xml"])
        #expect(run.files()["Skyve/SubscriptionTransfer.xml"] == skyve)
    }

    // MARK: Steam commands

    @Test("re-downloads packages through Steam's console, 20 per command, newest-queued first, then shows Steam's downloads")
    func redownloadCommands() {
        let ids = (1...45).map { WorkshopID(UInt64(1000 + $0)) }

        let commands = WorkshopSteamCommand.redownload(ids)

        #expect(commands.count == 4)
        #expect(commands.dropLast().allSatisfy { $0.arguments.first == "steam://open/console" && $0.arguments.count == 2 })
        let downloads = commands.dropLast().map { $0.arguments[1].matches(of: /\+workshop_download_item 255710 (\d+)/).map { String($0.output.1) } }
        #expect(downloads.map(\.count) == [20, 20, 5])
        #expect(downloads.flatMap { $0 } == ids.reversed().map(\.description))
        #expect(commands[0].arguments[1].hasPrefix(" +workshop_download_item 255710 1045 +workshop_download_item 255710 1044"))
        #expect(commands.last?.arguments == ["steam://open/downloads"])
        #expect(WorkshopSteamCommand.redownload([]).isEmpty)
    }

    // MARK: Helpers

    /// Adds a Workshop id to the blacklist of the imported copy of the Compatibility snapshot.
    static func plantBlacklisted(_ id: UInt64, in copy: TemporaryFixtures) throws {
        let url = copy.url(TemporaryFixtures.importedCatalogue)
        var data = try Data(contentsOf: url)
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        var catalogue = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        catalogue["BlackListedIds"] = ((catalogue["BlackListedIds"] as? [UInt64]) ?? []) + [id]
        try JSONSerialization.data(withJSONObject: catalogue).write(to: url)
    }

    /// Adds reviews to the imported copy of the Compatibility snapshot, never the bottle's.
    static func plantReviews(_ entries: [[String: Any]], in copy: TemporaryFixtures) throws {
        let url = copy.url(TemporaryFixtures.importedCatalogue)
        var data = try Data(contentsOf: url)
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        var catalogue = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        catalogue["Packages"] = try #require(catalogue["Packages"] as? [[String: Any]]) + entries
        try JSONSerialization.data(withJSONObject: catalogue).write(to: url)
    }

    /// Steam's record learns of a newer version of `id` than the one downloaded.
    static func waitingUpdate(for id: WorkshopID, in copy: TemporaryFixtures) throws {
        precondition(id == transferMod)
        let text = try copy.read(record)
        try copy.write(text.replacing("\"latest_manifest\"\t\t\"\(transferModManifest)\"", with: "\"latest_manifest\"\t\t\"1\""), to: record)
    }

    /// Steam downloads the update: it rewrites the item's files and records the new manifest.
    static func steamDownloadsUpdate(for id: WorkshopID, in copy: TemporaryFixtures) throws {
        let folder = "\(workshop)/\(id)"
        for file in try FileManager.default.subpathsOfDirectory(atPath: copy.url(folder).path(percentEncoded: false)) {
            let url = copy.url("\(folder)/\(file)")
            if !FileManager.default.directoryExists(atPath: url.path(percentEncoded: false)) {
                try FixtureCapture.placeholder.write(to: url)
            }
        }
        let text = try copy.read(record)
        try copy.write(text.replacing("\"\(transferModManifest)\"", with: "\"1\""), to: record)
    }

    static func setFileDates(of ids: [WorkshopID], in copy: TemporaryFixtures, to date: Date) throws {
        for id in ids {
            let folder = copy.url("\(workshop)/\(id)")
            for file in try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false)) {
                try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.appending(path: file).path(percentEncoded: false))
            }
        }
    }

    static func transfer(subscribe: [UInt64]?, unsubscribe: [UInt64]?) -> String {
        func list(_ name: String, _ ids: [UInt64]?) -> String {
            guard let ids else { return "" }
            if ids.isEmpty { return "  <\(name) />\r\n" }
            return "  <\(name)>\r\n" + ids.map { "    <unsignedLong>\($0)</unsignedLong>\r\n" }.joined() + "  </\(name)>\r\n"
        }
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?>\r\n<SubscriptionTransfer>\r\n"
            + list("SubscribeTo", subscribe) + list("UnsubscribingFrom", unsubscribe) + "</SubscriptionTransfer>"
    }

    /// Every file under `folder`, with its size and modification date.
    static func snapshot(of folder: URL) throws -> [String: [Double]] {
        var files: [String: [Double]] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false)) {
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.appending(path: path).path(percentEncoded: false))
            files[path] = [
                Double((attributes[.size] as? Int) ?? -1),
                (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1,
            ]
        }
        return files
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}

private extension FileManager {
    func directoryExists(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
