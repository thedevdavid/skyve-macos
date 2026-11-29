import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Troubleshooting session")
struct TroubleshootingTests {
    static let start = Date(timeIntervalSince1970: 1_795_600_000)
    static let requiredMods: Set<Package.ID> = [.workshop(2040656402), .workshop(2041457644), .workshop(2881031511)]

    // MARK: Finding the item at fault

    @Test("finds a planted asset by halving the Current playset's assets, in no more rounds than halving takes")
    func findsPlantedAsset() async throws {
        let fixtures = try Bench()
        let plan = try await fixtures.core().troubleshootingPlan(.assets)
        let suspects = plan.suspects.flatMap { $0 }
        #expect(suspects.count == 18)
        // 18 halves to 9, then 5 or 4, so a session takes 4 or 5 rounds.
        #expect(plan.totalRounds == 5)

        for planted in suspects {
            let bench = try Bench()
            let (found, rounds) = try await bench.troubleshoot(.assets) { library in
                library.packages.flatMap(\.assets).contains { $0.isIncluded && bench.matches($0.gamePath, planted) }
            }
            #expect(found == [planted])
            #expect((4...plan.totalRounds).contains(rounds))
        }
    }

    @Test("finds a planted mod among the Current playset's 8 included mods in exactly 3 rounds")
    func findsPlantedMod() async throws {
        let fixtures = try Bench()
        let plan = try await fixtures.core().troubleshootingPlan(.mods)
        let suspects = plan.suspects.flatMap { $0 }
        #expect(suspects.count == 8)
        #expect(plan.totalRounds == 3)

        for planted in suspects {
            let bench = try Bench()
            let (found, rounds) = try await bench.troubleshoot(.mods) { library in
                library.packages.contains { $0.modState?.isIncluded == true && bench.matches($0.gamePath, planted) }
            }
            #expect(found == [planted])
            #expect(rounds == 3)
        }
    }

    /// The player lacks one item the playset leaves out: each round adds half of the left-out
    /// items, and the answer "still lacking" means it is among the half not added.
    @Test("finds a planted item the Current playset leaves out by adding half of the left-out items each round", arguments: TroubleshootingKind.allCases)
    func findsLeftOutItem(kind: TroubleshootingKind) async throws {
        let fixtures = try Bench()
        let plan = try await fixtures.core().troubleshootingPlan(kind, cause: .leftOutItem)
        let suspects = plan.suspects.flatMap { $0 }
        #expect(suspects.count > 1)
        #expect(plan.suspects.allSatisfy { $0.count == 1 })
        #expect(!suspects.contains { $0.relativePath.contains("2040656402") })

        for planted in [suspects.first, suspects[suspects.count / 2], suspects.last].compactMap({ $0 }) {
            let bench = try Bench()
            let (found, rounds) = try await bench.troubleshoot(kind, cause: .leftOutItem) { library in
                let loaded = library.packages.contains { $0.modState?.isIncluded == true && bench.matches($0.gamePath, planted) }
                    || library.packages.flatMap(\.assets).contains { $0.isIncluded && bench.matches($0.gamePath, planted) }
                return !loaded
            }
            #expect(found == [planted])
            #expect(rounds <= plan.totalRounds)
        }
    }

    @Test("a recent item is one with a file changed since midnight seven days ago; only those are suspects", arguments: TroubleshootingKind.allCases)
    func recentItems(kind: TroubleshootingKind) async throws {
        let bench = try Bench()
        let calendar = Calendar(identifier: .gregorian)
        let now = Self.start
        let cutoff = try #require(calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)))
        let included = try await bench.core().troubleshootingPlan(kind).suspects.flatMap { $0 }
        try #require(included.count > 2)
        // Git keeps no modification dates, so every file is set old, then two items recent:
        // one changed just after the cutoff, one with only a Finder file changed since.
        try bench.setModificationDates(to: cutoff.addingTimeInterval(-60))
        let recent = included[0]
        let finderOnly = included[1]
        try await bench.touch(recent, at: cutoff.addingTimeInterval(60))
        try await bench.touchFinderFile(next: finderOnly, at: now)

        let plan = try await bench.core().troubleshootingPlan(kind, cause: .recentItem, now: now, calendar: calendar)

        #expect(plan.suspects.flatMap { $0 } == [recent])
    }

    // MARK: Before a session

    /// Skyve's strict check: a Workshop package of the playset whose folder size differs from
    /// Steam's is a broken download; a matching size, a **Required mod** or a cause that adds
    /// left-out items never is. The clean re-download moves only those folders, to the Trash.
    @Test("finds broken downloads by size, never a matching one or a Required mod, and the clean re-download moves only them to the Trash")
    func brokenDownloads() async throws {
        let bench = try Bench()
        let core = bench.core()
        // Every item gets Trade Sample Manager's own folder size, so only it matches.
        _ = try await core.refreshWorkshopUpdates(using: DetailsSteamAPI(result: 1, timeUpdated: Self.start, fileSize: 3771))

        let checks = await core.troubleshootingChecks(.includedItem)
        let broken = Set(checks.brokenDownloads.map(\.id))

        #expect(!broken.isEmpty)
        #expect(!broken.contains(2810000000))
        #expect(!broken.contains(2040656402))
        #expect(checks.brokenDownloads.allSatisfy { $0.serverSize == 3771 && $0.localSize != 3771 })
        #expect(await core.troubleshootingChecks(.leftOutItem).brokenDownloads.isEmpty)

        let trash = try FakeTrash()
        let outcome = try await core.cleanRedownload(checks.brokenDownloads.map(\.id), trash: trash)
        #expect(Set(trash.moved.map(\.lastPathComponent)) == Set(broken.map(\.description)))
        #expect(outcome.trash.failed.isEmpty)
        #expect(outcome.downloads == WorkshopSteamCommand.redownload(checks.brokenDownloads.map(\.id)))
        #expect(await core.troubleshootingChecks(.includedItem).brokenDownloads.isEmpty)
    }

    @Test("Required mods are never suspects and stay included and enabled in every round")
    func requiredModsStay() async throws {
        let bench = try Bench()
        let core = bench.core()

        var step = try await core.startTroubleshooting(.mods, now: Self.start)
        while !step.session.isFinished {
            let library = await core.library()
            for package in library.packages where Self.requiredMods.contains(package.id) {
                #expect(package.modState?.isIncluded == true)
                #expect(package.modState?.enabled == .enabled)
            }
            #expect(!step.session.suspects.flatMap { $0 }.contains { $0.relativePath.contains("2040656402") })
            step = try await core.answerTroubleshooting(problemStillThere: true)
        }
    }

    @Test("mods the snapshot says need each other are kept or left out together to the end, so the pair is what the session finds")
    func pairedModsTogether() async throws {
        let bench = try Bench()
        // Trade Sample Manager needing CS Sample Map, as an author could declare it.
        try await bench.editSnapshot(2810000000) { entry in
            var interactions = entry["Interactions"] as? [[String: Any]] ?? []
            interactions.append(["Type": 7, "Action": 0, "Packages": [841000000], "Note": "", "Notification": 0])
            entry["Interactions"] = interactions
        }
        let core = bench.core()

        let plan = try await core.troubleshootingPlan(.mods)
        #expect(plan.suspects.count == 7)
        let pair = try #require(plan.suspects.first { $0.count == 2 }).map(\.gamePath)
        #expect(pair.allSatisfy { $0.hasSuffix("2810000000") || $0.hasSuffix("841000000") })

        // The problem comes from the pair, so every answer follows where the pair went.
        var step = try await core.startTroubleshooting(.mods, now: Self.start)
        while !step.session.isFinished {
            let leftOut = Set(step.session.leftOut.map(\.gamePath))
            #expect(leftOut.isSuperset(of: pair) || leftOut.isDisjoint(with: pair))
            let kept = step.session.underTest.flatMap { $0 }.contains { $0.gamePath == pair[0] }
            step = try await core.answerTroubleshooting(problemStillThere: kept)
        }
        #expect(Set(step.session.found?.map(\.gamePath) ?? []) == Set(pair))
        #expect(step.session.round <= plan.totalRounds)
    }

    // MARK: Restart and restore

    @Test("a session survives a restart and carries on where it was")
    func survivesRestart() async throws {
        let bench = try Bench()
        let first = bench.core()
        _ = try await first.startTroubleshooting(.mods, now: Self.start)
        let answered = try await first.answerTroubleshooting(problemStillThere: false).session

        let restarted = bench.core()

        #expect(restarted.troubleshootingSession() == answered)
        #expect(await restarted.troubleshootingRoundPreview()?.changesNothing == true)
        let next = try await restarted.answerTroubleshooting(problemStillThere: true).session
        #expect(next.round == answered.round + 1)
    }

    @Test("stopping applies the original playset again and ends the session")
    func stopRestores() async throws {
        let bench = try Bench()
        let core = bench.core()
        _ = try await core.apply(playsetNamed: "Yo")
        let before = await Bench.states(core.library())

        _ = try await core.startTroubleshooting(.mods, now: Self.start)
        _ = try await core.answerTroubleshooting(problemStillThere: false)
        #expect(await Bench.states(core.library()) != before)
        let outcome = try await core.stopTroubleshooting(.restore)

        guard case .applied? = outcome else {
            Issue.record("the playset wasn't applied again: \(String(describing: outcome))")
            return
        }
        #expect(await Bench.states(core.library()) == before)
        #expect(await core.applyPreview(ofPlaysetNamed: "Yo")?.changesNothing == true)
        #expect(core.troubleshootingSession() == nil)
    }

    @Test("stopping can keep the round instead: the playset is edited to what the round applies, a finding included", arguments: [
        (TroubleshootingCause.includedItem, TroubleshootingKind.mods, false), (.leftOutItem, .mods, false), (.includedItem, .assets, false),
        (.leftOutItem, .assets, false), (.includedItem, .mods, true), (.leftOutItem, .mods, true),
    ])
    func stopKeepsRound(cause: TroubleshootingCause, kind: TroubleshootingKind, finished: Bool) async throws {
        let bench = try Bench()
        let core = bench.core()
        var step = try await core.startTroubleshooting(kind, cause: cause, now: Self.start)
        repeat {
            step = try await core.answerTroubleshooting(problemStillThere: false)
        } while finished && !step.session.isFinished
        let round = await Bench.states(core.library())
        let name = step.session.playsetName

        try await core.stopTroubleshooting(.keepRound)

        #expect(core.troubleshootingSession() == nil)
        #expect(await Bench.states(core.library()) == round)
        #expect(await core.applyPreview(ofPlaysetNamed: name)?.changesNothing == true)
        let playset = try #require(await core.playsets().playsets.first { $0.name == name })
        let library = await core.library()
        let modPaths = playset.mods.compactMap { entry in library.packages.first { $0.id == entry.package }?.gamePath }
        let entries = Set((modPaths + playset.assets.compactMap(\.gamePath)).map { $0.lowercased() })
        #expect(!(step.session.leftOut + step.session.added).isEmpty)
        for item in step.session.leftOut + step.session.added {
            #expect(entries.contains(item.gamePath.lowercased()) == step.session.added.contains(item))
        }
    }

    // MARK: Following the game

    @Test("a round moves on by itself: the game starting with it waits for the game to quit, then for the answer; a new round starts over")
    func stagesFollowGame() async throws {
        let bench = try Bench()
        let probe = FakeProcessProbe()
        let core = bench.core(probe)
        _ = try await core.startTroubleshooting(.mods, now: Self.start)
        #expect(await core.followTroubleshootingGame()?.session.stage == .waitingForLaunch)

        probe.set(gameRunning: true, skyveRunning: false)
        #expect(await core.followTroubleshootingGame()?.session.stage == .waitingForQuit)
        #expect(await core.followTroubleshootingGame()?.session.stage == .waitingForQuit)
        probe.set(gameRunning: false, skyveRunning: false)
        #expect(await core.followTroubleshootingGame()?.asksForAnswer == true)
        #expect(core.troubleshootingSession()?.stage == .waitingForAnswer)
        #expect(await core.followTroubleshootingGame()?.asksForAnswer == false)

        let next = try await core.answerTroubleshooting(problemStillThere: true)
        #expect(next.session.stage == .waitingForLaunch)
    }

    @Test("a round waiting as a Pending apply doesn't move on while the game that was running when it was asked for plays and quits")
    func pendingRoundWaits() async throws {
        let bench = try Bench()
        let probe = FakeProcessProbe(gameRunning: true)
        let core = bench.core(probe)
        _ = try await core.startTroubleshooting(.mods, now: Self.start)

        #expect(await core.followTroubleshootingGame()?.session.stage == .waitingForLaunch)
        probe.set(gameRunning: false, skyveRunning: false)
        #expect(await core.followTroubleshootingGame()?.session.stage == .waitingForLaunch)
    }

    // MARK: While the game runs

    @Test("a round asked for while the game runs becomes a Pending apply of that round, which runs once the game quits", arguments: [TroubleshootingCause.includedItem, .leftOutItem])
    func roundWhileGameRuns(cause: TroubleshootingCause) async throws {
        let bench = try Bench()
        let probe = FakeProcessProbe(gameRunning: true)
        let core = bench.core(probe)

        let step = try await core.startTroubleshooting(.mods, cause: cause, now: Self.start)

        guard case .success(.pending(let pending)) = step.apply else {
            Issue.record("the round wasn't kept for later: \(String(describing: step.apply))")
            return
        }
        #expect(pending.leftOutGamePaths == step.session.leftOut.map(\.gamePath).sorted())
        #expect(pending.addedGamePaths == step.session.added.map(\.gamePath).sorted())
        #expect(pending.isTroubleshootingRound)
        #expect(await core.troubleshootingRoundPreview()?.changesNothing == false)

        _ = await elements(of: core.pendingApplyUpdates()) { update in
            if case .status(_?) = update { probe.set(gameRunning: false, skyveRunning: false) }
            return update == .status(nil)
        }
        #expect(await core.troubleshootingRoundPreview()?.changesNothing == true)
    }

    // MARK: Closed gate

    @Test("with the closed gate a session shows each round's Apply preview, applies nothing, and stopping just ends it")
    func closedGate() async throws {
        let bench = try Bench()
        let core = Core.open(roots: bench.roots, processProbe: FakeProcessProbe())
        let before = try bench.gameData()

        let step = try await core.startTroubleshooting(.mods, now: Self.start)

        #expect(step.apply == .failure(.write(.refused(.readOnlyModeOn))))
        let preview = try #require(await core.troubleshootingRoundPreview())
        #expect(!preview.changesNothing)
        let next = try await core.answerTroubleshooting(problemStillThere: true)
        #expect(next.session.round == 2)
        #expect(try await core.stopTroubleshooting(.keepRound) == nil)
        #expect(core.troubleshootingSession() == nil)
        #expect(try bench.gameData() == before)
    }
}

/// A temporary copy of the fixtures with its own app storage, opened with writes allowed.
private final class Bench {
    let copy: TemporaryFixtures
    let roots: Roots

    init() throws {
        copy = try TemporaryFixtures()
        var roots = copy.roots
        roots.appStorage = copy.url("AppStorage")
        self.roots = roots
    }

    func core(_ probe: FakeProcessProbe = FakeProcessProbe()) -> Core {
        Core.open(roots: roots, processProbe: probe, writePolicy: .allowing)
    }

    /// Imports the Compatibility snapshot, then edits one package's entry in the imported copy.
    func editSnapshot(_ id: UInt64, _ edit: (inout [String: Any]) -> Void) async throws {
        try core().importCompatibilitySnapshot(now: TroubleshootingTests.start)
        try copy.editImportedSnapshot(id, edit)
    }

    /// Whether a game path is the one a suspect names, compared ignoring case as the game does.
    func matches(_ gamePath: String, _ item: TroubleshootingItem) -> Bool {
        gamePath.lowercased() == item.gamePath.lowercased()
    }

    /// Runs a session to its end, answering each round from the **Game-side files**: the
    /// problem is still there while the planted item is loaded.
    func troubleshoot(
        _ kind: TroubleshootingKind, cause: TroubleshootingCause = .includedItem, problemStillThere: (Library) -> Bool
    ) async throws -> (found: [TroubleshootingItem]?, rounds: Int) {
        let core = core()
        var step = try await core.startTroubleshooting(kind, cause: cause, now: TroubleshootingTests.start)
        while !step.session.isFinished {
            guard case .success(.applied) = step.apply else {
                Issue.record("round \(step.session.round) wasn't applied: \(String(describing: step.apply))")
                return (nil, step.session.round)
            }
            step = try await core.answerTroubleshooting(problemStillThere: problemStillThere(await core.library()))
        }
        // The last round applies the finding, as Skyve keeps it: the problem is gone.
        guard case .success(.applied) = step.apply else {
            Issue.record("the finding wasn't applied: \(String(describing: step.apply))")
            return (step.session.found, step.session.round)
        }
        #expect(!problemStillThere(await core.library()))
        return (step.session.found, step.session.round)
    }

    /// Sets every file's modification date under the Workshop and local content folders.
    func setModificationDates(to date: Date) throws {
        for root in [roots.workshop, roots.gameData, roots.gameInstall] {
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path(percentEncoded: false))
            }
        }
    }

    /// Changes the date of the suspect's own file: an asset's `.crp`, or a file in a mod's folder.
    func touch(_ item: TroubleshootingItem, at date: Date) async throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: try await someFile(of: item).path(percentEncoded: false))
    }

    /// Writes a `.DS_Store` next to the suspect's file, dated `date`.
    func touchFinderFile(next item: TroubleshootingItem, at date: Date) async throws {
        let finder = try await someFile(of: item).deletingLastPathComponent().appending(path: ".DS_Store")
        try Data().write(to: finder)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: finder.path(percentEncoded: false))
    }

    /// The suspect's file in the copy, as the library finds it: an asset's `.crp`, or the
    /// first file in a mod's folder.
    private func someFile(of item: TroubleshootingItem) async throws -> URL {
        let library = await core().library()
        if let asset = library.packages.flatMap(\.assets).first(where: { matches($0.gamePath, item) }) {
            return URL(filePath: asset.path)
        }
        let package = try #require(library.packages.first { matches($0.gamePath, item) })
        let files = FileManager.default.enumerator(at: package.folder, includingPropertiesForKeys: [.isRegularFileKey])
        while let file = files?.nextObject() as? URL {
            if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { return file }
        }
        throw CocoaError(.fileNoSuchFile)
    }

    /// Every file's bytes in the Game data folder, by path.
    func gameData() throws -> [String: Data] {
        var files: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(at: roots.gameData, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            files[url.path(percentEncoded: false)] = try Data(contentsOf: url)
        }
        return files
    }

    /// What the **Game-side files** say each mod and asset loads as.
    static func states(_ library: Library) -> [String: String] {
        var states: [String: String] = [:]
        for package in library.packages {
            if let state = package.modState {
                // A missing flag reads as disabled; excluding a mod writes it, as Skyve does.
                states[package.gamePath] = "\(state.isIncluded) \(state.enabled == .enabled)"
            }
            for asset in package.assets {
                states[asset.gamePath] = "\(asset.isIncluded)"
            }
        }
        return states
    }
}
