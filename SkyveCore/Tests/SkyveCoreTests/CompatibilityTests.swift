import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Compatibility report")
struct CompatibilityTests {
    static let importDate = Date(timeIntervalSince1970: 1_795_600_000)
    static let transferMod: WorkshopID = 2810000000
    static let sampleBins: WorkshopID = 1330000000
    static let garbageBinManager: WorkshopID = 2105000000
    static let recallMod: WorkshopID = 2840000000
    static let oldHarmony: WorkshopID = 2360000000
    static let combinedMod: WorkshopID = 3110000000
    static let controllerMod: WorkshopID = 2820000000
    static let networksMod: WorkshopID = 2650000000

    // MARK: Snapshot

    @Test("importing copies Wine Skyve's catalogue into the app's storage as the snapshot, with the import date")
    func importsSnapshot() throws {
        let fixtures = try ImportedFixtures()

        let snapshot = try fixtures.core.importCompatibilitySnapshot(now: Self.importDate)

        #expect(snapshot.importedAt == Self.importDate)
        #expect(snapshot.bottle == "Skyve")
        #expect(snapshot.packageCount == 11)
        #expect(fixtures.core.compatibilitySnapshot() == .imported(snapshot))
        let bottle = "CrossOver/Bottles/Skyve/drive_c/users/crossover/AppData/Local/Skyve-CS1/CompatibilityDataCache.json"
        #expect(try fixtures.copy.read("AppStorage/Compatibility/Snapshot/CompatibilityDataCache.json") == fixtures.copy.read(bottle))
    }

    // MARK: Snapshot rules

    @Test("a mod incompatible with a mod in use is reported, naming that mod")
    func incompatiblePair() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.recallMod)

        let report = await fixtures.core.compatibilityReport(scope: .installed)

        let item = try #require(report.items(for: .workshop(Self.recallMod)).first { $0.category == .compatibility })
        #expect(item.severity == .warning)
        #expect(item.related.map(\.id) == [Self.transferMod])
        #expect(item.related.first?.name == "Trade Sample Manager v3.1.16")
    }

    @Test("a mod with the same functionality as one in use is reported")
    func sameFunctionality() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.controllerMod)

        let report = await fixtures.core.compatibilityReport(scope: .installed)

        let item = try #require(report.items(for: .workshop(Self.transferMod)).first { $0.category == .compatibility })
        #expect(item.severity == .caution)
        #expect(item.related.map(\.id) == [Self.controllerMod])
        #expect(item.action == .selectOne)
        #expect(item.preview == nil)
    }

    @Test("a broken item whose successor is in use suggests unsubscribing, with a preview of the change")
    func succeededItem() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.oldHarmony)

        let report = await fixtures.core.compatibilityReport(scope: .installed)

        let items = report.items(for: .workshop(Self.oldHarmony))
        #expect(items.contains { $0.category == .stability && $0.severity == .critical && $0.action == .unsubscribe })
        let successor = try #require(items.first { $0.category == .successors })
        // Harmony 2.2.2-0 succeeds it, and is in use.
        #expect(successor.related.map(\.id) == [2040656402])
        #expect(successor.related.allSatisfy { $0.isInstalled })
        #expect(successor.action == .unsubscribe)
        let preview = try #require(successor.preview)
        #expect(preview.action == .unsubscribe)
        #expect(preview.changes.map(\.file) == ["SubscriptionTransfer.xml"])
        #expect(preview.changes.map(\.change) == ["Unsubscribe from 2360000000 (\(successor.packageName)) at the next game start"])
        #expect(preview.refusal == .readOnlyModeOn)
    }

    @Test("a mod's missing required items are reported, with a preview of subscribing to them")
    func missingRequiredItems() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.combinedMod)

        let report = await fixtures.core.compatibilityReport(scope: .installed)

        let item = try #require(report.items(for: .workshop(Self.combinedMod)).first { $0.category == .requiredPackages })
        #expect(item.severity == .missingDependency)
        #expect(item.related.map(\.id) == [3130000000, 3140000000, 3120000000])
        #expect(item.related.allSatisfy { !$0.isInstalled })
        #expect(item.preview?.changes.first?.file == "SubscriptionTransfer.xml")
        #expect(item.preview?.changes.first?.change.contains("3130000000") == true)
        #expect(item.preview?.refusal == .readOnlyModeOn)
    }

    @Test("an action on a mod that isn't in use is not suggested")
    func noActionWhenNotInUse() async throws {
        let fixtures = try ImportedFixtures.imported()
        let report = await fixtures.core.compatibilityReport(scope: .installed)

        // Error Sample Reporting is a test version Skyve says to unsubscribe from, but the
        // game files have no .enabled flag for it, so it doesn't load.
        let item = try #require(report.items(for: .workshop(2060000000)).first { $0.id.hasSuffix("#status0") })
        #expect(item.severity == .critical)
        #expect(item.action == nil)
    }

    @Test("the current playset's report names the playset and checks what it selects")
    func currentPlaysetScope() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.recallMod)

        let report = await fixtures.core.compatibilityReport(scope: .currentPlayset)

        #expect(report.playsetName == "Yo")
        // Cache Sample isn't in the playset, so nothing it would clash with is reported.
        #expect(!report.items(for: .workshop(Self.recallMod)).contains { $0.category == .compatibility })
        // The Waste Bins are, so their missing required item is.
        let bins = try #require(report.items(for: .workshop(Self.sampleBins)).first { $0.category == .requiredPackages })
        #expect(bins.related.map(\.id) == [Self.garbageBinManager])
        #expect(bins.preview?.changes.map(\.file) == ["SubscriptionTransfer.xml"])
    }

    @Test("in Read-only mode, or while Skyve.exe runs, every report action is refused and writes nothing; with writes on, none is")
    func actionsAreRefusedInReadOnlyMode() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.oldHarmony)
        try fixtures.install(Self.combinedMod)
        let skyveRunning = try ImportedFixtures(skyveRunning: true, copy: fixtures.copy)
        let writable = Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let before = try FolderSnapshot(fixtures.copy.url(FixtureLayout.gameData))

        for (core, reason) in [(fixtures.core, ReadOnlyReason.readOnlyModeOn), (skyveRunning.core, .skyveRunning)] {
            let report = await core.compatibilityReport(scope: .currentPlayset)
            let previews = report.items.compactMap(\.preview)
            #expect(!previews.isEmpty)
            #expect(previews.allSatisfy { $0.refusal == reason })
            await #expect(throws: CompatibilityActionFailure.self) {
                try await core.performCompatibilityActions(CompatibilityReport.recommendedActions(among: report.items), scope: .currentPlayset)
            }
        }
        #expect(try FolderSnapshot(fixtures.copy.url(FixtureLayout.gameData)) == before)
        let report = await writable.compatibilityReport(scope: .currentPlayset)
        #expect(report.items.compactMap(\.preview).allSatisfy { $0.refusal == nil })
    }

    /// One report action, and what it must have written.
    enum ActionCase: String, CaseIterable, CustomTestStringConvertible {
        case unsubscribeFromSucceededItem
        case subscribeToMissingRequiredItems
        case excludeFromPlayset
        case excludeWhatOnlyTheGameFilesLoad
        case excludeTheOthers
        case unsubscribeFromTheOthers
        case includeInstalledMod
        case useTheSuccessor
        var testDescription: String { rawValue }
    }

    @Test("a report action writes what its preview says: the current playset's edit, applied, and the Subscription queue", arguments: ActionCase.allCases)
    func actionWritesItsPreview(_ action: ActionCase) async throws {
        let fixtures = try ImportedFixtures.imported()
        let houses: WorkshopID = 3520000000
        let mapMod: WorkshopID = 841000000
        func plant(_ id: WorkshopID, _ key: String, _ rule: [String: Any]) throws {
            try fixtures.copy.editImportedSnapshot(id.rawValue) { $0[key] = [rule] }
        }
        func status(_ type: Int, _ action: Int, _ packages: [WorkshopID] = []) -> [String: Any] {
            ["Type": type, "Action": action, "Packages": packages.map(\.rawValue), "Note": "", "Notification": 50]
        }
        // (the package the item is about, the scope checked)
        let (package, scope): (WorkshopID, CompatibilityScope)
        switch action {
        case .unsubscribeFromSucceededItem:
            try fixtures.install(Self.oldHarmony)
            (package, scope) = (Self.oldHarmony, .installed)
        case .subscribeToMissingRequiredItems:
            try fixtures.install(Self.combinedMod)
            (package, scope) = (Self.combinedMod, .installed)
        case .excludeFromPlayset:
            try plant(Self.transferMod, "Statuses", status(3, 7))
            (package, scope) = (Self.transferMod, .currentPlayset)
        case .excludeWhatOnlyTheGameFilesLoad:
            // A placeholder install loads in the game files but isn't in the playset, so the
            // edit changes nothing and the apply leaves it out.
            try fixtures.install(Self.oldHarmony)
            try plant(Self.oldHarmony, "Statuses", status(3, 7))
            (package, scope) = (Self.oldHarmony, .installed)
        case .excludeTheOthers:
            try plant(Self.transferMod, "Interactions", status(6, 8, [Self.sampleBins]))
            (package, scope) = (Self.transferMod, .currentPlayset)
        case .unsubscribeFromTheOthers:
            try plant(Self.transferMod, "Interactions", status(6, 5, [Self.sampleBins]))
            (package, scope) = (Self.transferMod, .currentPlayset)
        case .includeInstalledMod:
            // CS Sample Map is deprecated in the fixtures, and a deprecated item is never suggested.
            try fixtures.copy.editImportedSnapshot(mapMod.rawValue) { $0["Statuses"] = [] }
            try plant(Self.transferMod, "Interactions", status(7, 1, [mapMod]))
            (package, scope) = (Self.transferMod, .currentPlayset)
        case .useTheSuccessor:
            try plant(Self.transferMod, "Statuses", status(1, 6, [houses]))
            (package, scope) = (Self.transferMod, .currentPlayset)
        }
        let core = Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let report = await core.compatibilityReport(scope: scope)
        let item = try #require(report.items(for: .workshop(package)).first { item in
            switch (action, item.preview?.action) {
            case (.unsubscribeFromSucceededItem, .unsubscribe?), (.subscribeToMissingRequiredItems, .include?), (.includeInstalledMod, .include?),
                 (.excludeFromPlayset, .exclude?), (.excludeWhatOnlyTheGameFilesLoad, .exclude?), (.excludeTheOthers, .excludeOthers?), (.unsubscribeFromTheOthers, .unsubscribeOthers?), (.useTheSuccessor, .switchTo?): true
            default: false
            }
        })
        let preview = try #require(item.preview)

        let outcome = try await core.performCompatibilityActions([item.id], scope: scope)

        let yo = try #require(await core.playsets().current)
        let queue = core.subscriptionQueue()
        let tmEntries = yo.mods.filter { $0.package == .workshop(Self.transferMod) }
        switch action {
        case .unsubscribeFromSucceededItem:
            #expect(preview.changes.map(\.file) == ["SubscriptionTransfer.xml"])
            #expect(queue.unsubscribing == [Self.oldHarmony])
            #expect(outcome.unsubscribed == [Self.oldHarmony])
            #expect(outcome.playsetWrite == nil)
            let again = await core.compatibilityReport(scope: scope)
            #expect(again.items.first { $0.id == item.id }?.preview?.isQueued == true)
            #expect(!CompatibilityReport.recommendedActions(among: again.items).contains(item.id))
        case .subscribeToMissingRequiredItems:
            #expect(queue.subscribing == [3130000000, 3140000000, 3120000000])
            #expect(!outcome.downloads.isEmpty)
            #expect(outcome.playsetWrite == nil)
        case .excludeFromPlayset:
            #expect(preview.changes.map(\.file) == ["Profiles/Yo.json", "Game-side files"])
            #expect(tmEntries.isEmpty)
            #expect(try outcome.apply?.get() != nil)
            #expect(queue.isEmpty)
        case .excludeWhatOnlyTheGameFilesLoad:
            #expect(outcome.playsetWrite == .unchanged)
            #expect(try outcome.apply?.get() != nil)
            let installed = try #require(await core.library().package(.workshop(Self.oldHarmony)))
            #expect(installed.assets.allSatisfy { !$0.isIncluded })
        case .excludeTheOthers:
            #expect(!yo.assets.contains { $0.package == .workshop(Self.sampleBins) })
            #expect(tmEntries.count == 1)
        case .unsubscribeFromTheOthers:
            #expect(queue.unsubscribing == [Self.sampleBins])
            #expect(outcome.unsubscribed == [Self.sampleBins])
            #expect(outcome.playsetWrite == nil)
        case .includeInstalledMod:
            #expect(yo.mods.filter { $0.package == .workshop(mapMod) }.map(\.isEnabled) == [true])
        case .useTheSuccessor:
            #expect(preview.action == .switchTo([houses]))
            #expect(tmEntries.isEmpty)
            #expect(yo.assets.filter { $0.package == .workshop(houses) }.count == 4)
            #expect(queue.isEmpty)
        }
    }

    @Test("a report action never leaves out a Required mod, and Apply All runs every package's top action in one playset edit")
    func applyAllKeepsRequiredMods() async throws {
        let fixtures = try ImportedFixtures.imported()
        let harmony: WorkshopID = 2040656402
        for id in [harmony, Self.transferMod] {
            try fixtures.copy.editImportedSnapshot(id.rawValue) { entry in
                entry["Statuses"] = [["Type": 3, "Action": 7, "Packages": [], "Note": "", "Notification": 50]]
            }
        }
        try fixtures.install(Self.combinedMod)
        let core = Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let report = await core.compatibilityReport(scope: .installed)
        let harmonyItem = try #require(report.items(for: .workshop(harmony)).first { $0.action == .exclude })
        #expect(harmonyItem.preview == nil)

        let outcome = try await core.performCompatibilityActions(CompatibilityReport.recommendedActions(among: report.items), scope: .installed)

        let yo = try #require(await core.playsets().current)
        #expect(yo.mods.contains { $0.package == .workshop(harmony) })
        #expect(!yo.mods.contains { $0.package == .workshop(Self.transferMod) })
        #expect(core.subscriptionQueue().subscribing == [3130000000, 3140000000, 3120000000, Self.garbageBinManager])
        #expect(outcome.playsetWrite != .unchanged)
    }

    @Test("a bulk action changes the packages of the items it acts on, and never leaves out a Required mod", arguments: CompatibilityBulkAction.allCases)
    func bulkActionKeepsRequiredMods(_ action: CompatibilityBulkAction) async throws {
        let fixtures = try ImportedFixtures.imported()
        let harmony: WorkshopID = 2040656402
        // CS Sample Map is installed, deprecated in the fixtures, and not in the current playset.
        let mapMod: WorkshopID = 841000000
        for id in [harmony, Self.transferMod] {
            try fixtures.copy.editImportedSnapshot(id.rawValue) { entry in
                entry["Statuses"] = [["Type": 3, "Action": 7, "Packages": [], "Note": "", "Notification": 50]]
            }
        }
        let core = Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let report = await core.compatibilityReport(scope: .currentPlayset)
        let ids = [harmony, Self.transferMod, mapMod].compactMap { report.items(for: .workshop($0)).first?.id }
        try #require(ids.count == 3)

        let outcome = try await core.performCompatibilityBulkAction(action, on: ids, scope: .currentPlayset)

        let yo = try #require(await core.playsets().current)
        let queue = core.subscriptionQueue()
        #expect(yo.mods.contains { $0.package == .workshop(harmony) })
        #expect(!queue.unsubscribing.contains(harmony))
        switch action {
        case .include:
            #expect(yo.mods.filter { $0.package == .workshop(mapMod) }.map(\.isEnabled) == [true])
            #expect(try outcome.apply?.get() != nil)
            #expect(queue.isEmpty)
        case .exclude:
            #expect(!yo.mods.contains { $0.package == .workshop(Self.transferMod) })
            #expect(try outcome.apply?.get() != nil)
            #expect(queue.isEmpty)
        case .unsubscribe:
            #expect(Set(queue.unsubscribing) == [Self.transferMod, mapMod])
            // The ids the app moves to the Trash with ForceDownloadAndDeleteAsSoonAsRequested on,
            // never a Required mod.
            #expect(Set(outcome.unsubscribed) == [Self.transferMod, mapMod])
            #expect(outcome.playsetWrite == nil)
        }
    }

    /// One of the rules the shipped Skyve adds itself, from a package's type, links, Steam data
    /// or stability.
    enum SkyveRuleCase: String, CaseIterable, CustomTestStringConvertible {
        case notReviewedAsset
        case noSourceLink
        case shortDescription
        case notUpdatedSinceTheGameUpdate
        case musicPackNeedsItsMod
        case csmReupload
        case localCopy
        case brokenFromPatchIsAWarning
        case brokenSuggestsUnsubscribing
        case onlyNeededByAnExcludedMod
        case optionalTreatedAsRequired
        var testDescription: String { rawValue }
    }

    @Test("the rules the shipped Skyve adds itself are reported at its levels", arguments: SkyveRuleCase.allCases)
    func skyveOwnRules(_ rule: SkyveRuleCase) async throws {
        let fixtures = try ImportedFixtures.imported()
        let suburbs: WorkshopID = 2102000000
        let harmony: WorkshopID = 2040656402
        func edit(_ change: @escaping (inout [String: Any]) -> Void) throws {
            try fixtures.copy.editImportedSnapshot(Self.transferMod.rawValue, change)
        }
        // (the package, the end of the item's id, its severity, whether it suggests an action)
        let expected: (package: Package.ID, key: String, severity: CompatibilitySeverity, hasAction: Bool)
        switch rule {
        case .notReviewedAsset:
            expected = (.workshop(suburbs), "#not-reviewed", .info, false)
        case .noSourceLink:
            try edit { $0["Links"] = [] }
            expected = (.workshop(Self.transferMod), "#no-source", .warning, false)
        case .shortDescription:
            try fixtures.copy.editImportedSteamMods(Self.transferMod) { $0["Description"] = "Moves goods. [b]Fast[/b], really fast." }
            expected = (.workshop(Self.transferMod), "#short-description", .caution, true)
        case .notUpdatedSinceTheGameUpdate:
            expected = (.workshop(harmony), "#auto-deprecated", .info, false)
        case .musicPackNeedsItsMod:
            try edit { $0["Type"] = 1; $0["Interactions"] = [] }
            expected = (.workshop(Self.transferMod), "#type-required", .missingDependency, true)
        case .csmReupload:
            try edit { $0["Type"] = 7 }
            expected = (.workshop(Self.transferMod), "#type-reupload", .warning, true)
        case .localCopy:
            try fixtures.copy.editImportedSnapshot(841000000) { $0["FileName"] = "localLIGHTS.dll" }
            let localLights = try #require(await fixtures.core.library().packages.first { $0.folder.lastPathComponent == "LocalLights" })
            expected = (localLights.id, "#local-copy", .caution, false)
        case .brokenFromPatchIsAWarning:
            try edit { $0["Stability"] = 5 }
            expected = (.workshop(Self.transferMod), "#stability", .warning, false)
        case .brokenSuggestsUnsubscribing:
            try edit { $0["Stability"] = 4 }
            expected = (.workshop(Self.transferMod), "#stability", .critical, true)
        case .onlyNeededByAnExcludedMod:
            // Harmony, marked only a dependency to unsubscribe from, with no mod needing it.
            try fixtures.copy.editImportedSnapshot(harmony.rawValue) { $0["Statuses"] = [["Type": 6, "Action": 4, "Notification": 80]] }
            for requirer in [Self.transferMod, 2881031511] {
                try fixtures.copy.editImportedSnapshot(requirer.rawValue) { $0["Interactions"] = [] }
                try fixtures.copy.editImportedSteamMods(requirer) { $0["RequiredPackageIds"] = [] }
            }
            expected = (.workshop(harmony), "#status0", .critical, true)
        case .optionalTreatedAsRequired:
            try edit { $0["Interactions"] = [["Type": 8, "Action": 1, "Packages": [Self.controllerMod.rawValue], "Notification": 0]] }
            expected = (.workshop(Self.transferMod), "#interaction0", .missingDependency, true)
        }

        let report = await fixtures.core.compatibilityReport(scope: .currentPlayset, treatingOptionalAsRequired: rule == .optionalTreatedAsRequired)

        let item = try #require(report.items(for: expected.package).first { $0.id.hasSuffix(expected.key) }, "\(report.items(for: expected.package).map(\.id))")
        #expect(item.severity == expected.severity)
        #expect((item.action != nil) == expected.hasAction)
        switch rule {
        case .notReviewedAsset:
            // Skyve lists no package whose worst item is Info.
            #expect(!report.listedItems.contains { $0.package == expected.package })
        case .shortDescription:
            #expect(item.action == .unsubscribe)
            #expect(!CompatibilityReport.recommendedActions(among: report.items).contains(item.id))
        case .musicPackNeedsItsMod:
            #expect(item.related.map(\.id) == [2474585115])
        case .csmReupload:
            #expect(item.action == .switchTo([1558438291]))
        case .onlyNeededByAnExcludedMod:
            // Like Skyve, a mod whose Steam page needs it counts though it isn't in use: CS Sample
            // Map is in the playset but switched off.
            try fixtures.copy.editImportedSteamMods(841000000) { $0["RequiredPackageIds"] = [harmony.rawValue] }
            let needed = await fixtures.core.compatibilityReport(scope: .currentPlayset)
            #expect(!needed.items(for: expected.package).contains { $0.id.hasSuffix(expected.key) })
        case .optionalTreatedAsRequired:
            #expect(item.action == .include([Self.controllerMod]))
            // Off, as in Skyve by default, an optional item whose suggestion is to subscribe
            // reports nothing.
            let off = await fixtures.core.compatibilityReport(scope: .currentPlayset)
            #expect(!off.items(for: expected.package).contains { $0.id.hasSuffix(expected.key) })
        default:
            break
        }
    }

    // MARK: Snoozes

    static let importedSnoozes = "AppStorage/Compatibility/Snapshot/CompatibilitySnoozed.json"
    static let snoozes = "AppStorage/Compatibility/CompatibilitySnoozed.json"
    /// Skyve's entry for Compound Sample' missing required items: a required-packages report
    /// (2) from a required-packages interaction (7) whose action subscribes (1).
    static let combinedModSnooze = "  {\r\n    \"SteamId\": 3110000000,\r\n    \"ReportType\": 2,\r\n    \"StatusType\": 7,\r\n    \"StatusAction\": 1\r\n  }"

    @Test("an item Wine Skyve snoozed reads as snoozed, and counts toward neither its package's severity nor Apply All")
    func wineSkyveSnoozes() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.combinedMod)
        let imported = try fixtures.copy.read(Self.importedSnoozes)
        try fixtures.copy.write(String(imported.dropLast(2)) + ",\r\n" + Self.combinedModSnooze + "\r\n]", to: Self.importedSnoozes)

        let report = await fixtures.core.compatibilityReport(scope: .installed)

        let item = try #require(report.items(for: .workshop(Self.combinedMod)).first { $0.category == .requiredPackages })
        #expect(item.isSnoozed)
        #expect(report.severity(for: .workshop(Self.combinedMod)) == nil)
        #expect(!CompatibilityReport.recommendedActions(among: report.items).contains(item.id))
    }

    @Test("snoozing writes Skyve's bytes and unsnoozing restores them; a reset leaves an empty list that importing again doesn't replace")
    func snoozingKeepsSkyveBytes() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.combinedMod)
        let imported = try fixtures.copy.read(Self.importedSnoozes)
        let item = try #require(await fixtures.core.compatibilityReport(scope: .installed).items(for: .workshop(Self.combinedMod)).first { $0.category == .requiredPackages })

        try fixtures.core.setSnoozed(true, for: [item])
        #expect(try fixtures.copy.read(Self.snoozes) == String(imported.dropLast(2)) + ",\r\n" + Self.combinedModSnooze + "\r\n]")
        #expect(await fixtures.core.compatibilityReport(scope: .installed).items.first { $0.id == item.id }?.isSnoozed == true)

        try fixtures.core.setSnoozed(false, for: [item])
        #expect(try fixtures.copy.read(Self.snoozes) == imported)

        try fixtures.core.resetSnoozes()
        try fixtures.core.importCompatibilitySnapshot(now: Self.importDate)
        #expect(try fixtures.copy.read(Self.snoozes) == "[]")
    }

    // MARK: Another player's report

    @Test("another player's report reads from its JSON or a log zip, at Skyve's levels, leaving out damaged entries", arguments: ReportImportCase.allCases)
    func importsAnotherPlayersReport(_ input: ReportImportCase) throws {
        let core = Core.open(roots: FixtureLayout.roots(in: FixtureLayout.committedFolder), processProbe: FakeProcessProbe())
        let file = try ReportImportCase.write(input.contents, named: input.fileName)

        let report = try core.importedCompatibilityReport(from: file)

        #expect(report.fileName == input.fileName)
        // The number in the list is left out; the package with only a level-0 item stays.
        #expect(report.packages.map(\.name) == ["Broken Mod", "Test Build", "Needs DLC", "Optional Only"])
        #expect(report.packages.map(\.workshopID) == [9_900_000_001, 9_900_000_002, 9_900_000_003, nil])
        #expect(report.packages[3].items.isEmpty)
        let listed = report.listedItems.map { ListedItem(packageName: $0.packageName, severity: $0.severity, category: $0.category) }
        #expect(listed == [
            ListedItem(packageName: "Broken Mod", severity: .critical, category: .stability),
            ListedItem(packageName: "Broken Mod", severity: .warning, category: .compatibility),
            ListedItem(packageName: "Needs DLC", severity: .warning, category: .status),
            ListedItem(packageName: "Needs DLC", severity: .missingDependency, category: .missingDLC),
        ])
        let broken = report.listedItems[0]
        #expect(broken.note == "Crashes on load.")
        #expect(broken.suggestion == "Unsubscribe")
        // Named from the report's own package, or by id when nothing names it.
        #expect(report.listedItems[1].related.map(\.displayName) == ["Test Build", "Workshop item 9900000099"])
        #expect(report.listedItems[1].suggestion == nil)
        // The test build is only Info, so it isn't listed, as in this app's own report.
        #expect(report.packages[1].severity == .info)
    }

    @Test("this app's own log bundle's report reads back, from the bundle or from its JSON alone", arguments: [true, false])
    func importsOwnLogBundleReport(fromZip: Bool) async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.install(Self.oldHarmony)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zip = folder.appending(path: "skyve-macos-logs.zip")
        try await fixtures.core.saveLogBundle(to: zip, now: Self.importDate)
        var file = zip
        if !fromZip {
            file = folder.appending(path: "CompatibilityReport.json")
            let unzip = Process()
            unzip.executableURL = URL(filePath: "/usr/bin/unzip")
            unzip.arguments = ["-p", zip.path, "Skyve/CompatibilityReport.json"]
            let output = Pipe()
            unzip.standardOutput = output
            try unzip.run()
            let json = output.fileHandleForReading.readDataToEndOfFile()
            unzip.waitUntilExit()
            try #require(unzip.terminationStatus == 0)
            try json.write(to: file)
        }

        let imported = try fixtures.core.importedCompatibilityReport(from: file)

        // What the bundle holds: the report of what the game loads now, warning level and up.
        let own = await fixtures.core.compatibilityReport(scope: .installed).items.filter { $0.severity >= .warning }
        try #require(!own.isEmpty)
        func key(_ name: String, _ severity: CompatibilitySeverity, _ category: CompatibilityCategory, _ related: [WorkshopID]) -> String {
            "\(name)|\(severity.rawValue)|\(category.rawValue)|\(related.map(\.rawValue))"
        }
        #expect(imported.listedItems.map { key($0.packageName, $0.severity, $0.category, $0.related.map(\.id)) }.sorted()
            == own.map { key($0.packageName, $0.severity, $0.category, $0.related.map(\.id)) }.sorted())
        // One package for all of a package's items.
        #expect(imported.packages.count == Set(own.map(\.package)).count)
        #expect(Set(imported.packages.compactMap(\.workshopID)) == Set(own.compactMap { item -> WorkshopID? in if case .workshop(let id) = item.package { id } else { nil } }))
    }

    @Test("a file that isn't another player's report is refused", arguments: ReportImportDamage.allCases)
    func refusesDamagedReport(_ damage: ReportImportDamage) throws {
        let core = Core.open(roots: FixtureLayout.roots(in: FixtureLayout.committedFolder), processProbe: FakeProcessProbe())
        let file = try ReportImportCase.write(damage.contents, named: damage.fileName)

        #expect(throws: damage.failure) { try core.importedCompatibilityReport(from: file) }
    }

    // MARK: Steam rules

    @Test("with no snapshot, an item whose Steam title says it is broken is reported")
    func steamBrokenTitle() async throws {
        let fixtures = try ImportedFixtures()
        try fixtures.install(Self.networksMod)
        try await fixtures.core.refreshSteamDetails(for: fixtures.core.library(), using: RecordedSteamWebAPI(), now: Self.importDate)

        let report = await fixtures.core.compatibilityReport(scope: .installed)

        let item = try #require(report.items(for: .workshop(Self.networksMod)).first)
        #expect(item.source == .steam)
        #expect(item.id.hasSuffix("#steam-broken"))
        #expect(item.category == .stability)
        #expect(item.severity == .critical)
    }
}

/// What an imported report lists of an item, leaving out its sentence.
struct ListedItem: Equatable {
    var packageName: String
    var severity: CompatibilitySeverity
    var category: CompatibilityCategory
}

/// Another player's report, as Skyve's `LogUtil.AddCompatibilityReport` writes it: Newtonsoft's
/// indented JSON of its `CompatibilityInfo` list, with enums as numbers and no message or level.
/// Built here from the format read in the shipped Skyve's IL; it isn't a captured golden. It
/// holds a field Skyve doesn't write, a package with no `DtoPackage`, a type only Skyve adds
/// (MissingDlc, 1000), an unknown interaction type, a damaged item and a number where a package
/// should be.
enum ReportImportCase: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case json, logZip, storedLogZip, forwardSlashLogZip

    var testDescription: String { rawValue }
    var fileName: String { self == .json ? "CompatibilityReport.json" : "LogFiles.zip" }

    static let report = Data(#"""
    [
      {
        "ReportItems": [
          {
            "PackageId": 9900000001, "PackageName": "Broken Mod", "Type": 0, "Packages": [],
            "LocaleKey": "Stability_Broken", "LocaleParams": ["Broken Mod", 3],
            "StatusDTO": { "Action": 4, "Packages": null, "Note": "Crashes on load.", "IntType": 4, "Type": "StabilityStatus" }
          },
          {
            "PackageId": 9900000001, "PackageName": "Broken Mod", "Type": 5, "Packages": [{ "Id": 9900000002 }, { "Id": 9900000099 }],
            "LocaleKey": null, "LocaleParams": null,
            "StatusDTO": { "Action": 0, "Packages": [9900000002], "Note": "", "IntType": 4, "Type": "PackageInteraction" }
          }
        ],
        "DtoPackage": {
          "LocalSize": 1024, "LocalTime": "2026-11-20T10:00:00+01:00", "Folder": "C:\\Steam\\workshop\\9900000001",
          "IsMod": true, "IsLocal": false, "IsBuiltIn": false, "FilePath": "C:\\Steam\\workshop\\9900000001\\Broken.dll",
          "Id": 9900000001, "Name": "Broken Mod", "Url": "https://steamcommunity.com/workshop/filedetails/?id=9900000001",
          "Tags": ["not", "written", "by", "Skyve"]
        }
      },
      {
        "ReportItems": [
          {
            "PackageId": 9900000002, "PackageName": "Test Build", "Type": 7, "Packages": [],
            "StatusDTO": { "Action": 0, "Packages": [], "Note": null, "IntType": 5, "Type": "PackageStatus" }
          }
        ],
        "DtoPackage": { "Id": 9900000002, "Name": "Test Build", "IsMod": true, "IsLocal": false }
      },
      {
        "ReportItems": [
          {
            "PackageId": 9900000003, "PackageName": "Needs DLC", "Type": 4, "Packages": [],
            "StatusDTO": { "Action": 0, "Packages": [], "Note": null, "IntType": 1000, "Type": "PackageStatus" }
          },
          {
            "PackageId": 9900000003, "PackageName": "Needs DLC", "Type": 7, "Packages": [],
            "StatusDTO": { "Action": 7, "Packages": [], "Note": null, "IntType": 4242, "Type": "PackageInteraction" }
          },
          { "PackageId": "not a number", "StatusDTO": 3 }
        ],
        "DtoPackage": null
      },
      5,
      {
        "ReportItems": [
          {
            "PackageId": 0, "PackageName": "Optional Only", "Type": 3, "Packages": [{ "Id": 9900000004 }],
            "StatusDTO": { "Action": 0, "Packages": [9900000004], "Note": null, "IntType": 8, "Type": "PackageInteraction" }
          }
        ],
        "DtoPackage": { "Id": 0, "Name": "Optional Only", "IsMod": false, "IsLocal": true }
      }
    ]
    """#.utf8)

    var contents: Data {
        let log = (name: "log_simple.txt", contents: Data("A log line\r\n".utf8))
        switch self {
        case .json: return Self.report
        case .logZip: return TestZip.make([log, (name: #"Skyve\CompatibilityReport.json"#, contents: Self.report)])
        case .storedLogZip: return TestZip.make([(name: #"Skyve\CompatibilityReport.json"#, contents: Self.report)], method: .stored)
        case .forwardSlashLogZip: return TestZip.make([(name: "Skyve/CompatibilityReport.json", contents: Self.report)])
        }
    }

    /// Writes a file to import into a new temporary folder, outside every root.
    static func write(_ contents: Data, named name: String) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/\(name)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file)
        return file
    }
}

/// A file an import of another player's report must refuse.
enum ReportImportDamage: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case notJSON, truncatedJSON, notAList, noPackages, zipWithoutReport, truncatedZip, damagedEntry

    var testDescription: String { rawValue }
    var fileName: String { [.zipWithoutReport, .truncatedZip, .damagedEntry].contains(self) ? "LogFiles.zip" : "CompatibilityReport.json" }

    var contents: Data {
        let report = ReportImportCase.report
        switch self {
        case .notJSON: return Data("{ not json".utf8)
        case .truncatedJSON: return report.dropLast(40)
        case .notAList: return Data(#"{ "ReportItems": [] }"#.utf8)
        case .noPackages: return Data(#"[1, "two"]"#.utf8)
        case .zipWithoutReport: return TestZip.make([(name: #"Skyve\LogProfile.json"#, contents: Data("{}".utf8))])
        case .truncatedZip: return TestZip.make([(name: #"Skyve\CompatibilityReport.json"#, contents: report)]).dropLast(30)
        case .damagedEntry:
            // The directory still points at the entry, but its compressed stream is spoilt.
            var zip = TestZip.make([(name: #"Skyve\CompatibilityReport.json"#, contents: report)])
            zip.replaceSubrange(70..<90, with: Data(repeating: 0xFF, count: 20))
            return zip
        }
    }

    var failure: ReportImportFailure {
        switch self {
        case .notJSON, .truncatedJSON: .notAReport("it isn't valid JSON")
        case .notAList: .notAReport("it isn't a list of packages")
        case .noPackages: .notAReport("it lists no packages")
        case .zipWithoutReport: .noReportInZip
        case .truncatedZip: .unreadable("it isn't a zip file")
        case .damagedEntry: .unreadable("the zip file is damaged")
        }
    }
}
