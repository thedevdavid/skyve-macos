import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Notifications")
struct NotificationsTests {
    static let workshop = "Steam/steamapps/workshop/content/255710"

    @Test("reports nothing for the packages the first run starts with, then new and updated packages since the last run, as Skyve's LastPackages.json does")
    func packagesSinceLastSession() async throws {
        let copy = try TemporaryFixtures()
        var roots = copy.roots
        roots.appStorage = copy.url("AppStorage")
        let core = Core.open(roots: roots, processProbe: FakeProcessProbe())
        let first = await core.library()
        let packages = first.packages.filter { if case .workshop = $0.id { true } else { false } }
        let updated = try #require(packages.first)
        let removed = try #require(packages.last)

        // The first run has no record: its packages stand in, though every package is unknown.
        var firstRun = core.lastSessionPackages()
        #expect(await core.packagesSinceLastSession(in: first, comparedWith: &firstRun).isEmpty)
        // An unchanged library, with the fixtures' fractional modification dates, reports nothing.
        #expect(await core.packagesSinceLastSession(in: await core.library(), comparedWith: &firstRun).isEmpty)
        // A library with no packages is never recorded over the last run's.
        var empty = first
        empty.packages = []
        #expect(await core.packagesSinceLastSession(in: empty, comparedWith: &firstRun).isEmpty)

        try copy.write("new", to: "\(Self.workshop)/3333333333/New.crp")
        let file = try #require(FileManager.default.enumerator(at: updated.folder, includingPropertiesForKeys: nil)?.nextObject() as? URL)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(60)], ofItemAtPath: file.path(percentEncoded: false))
        try FileManager.default.removeItem(at: removed.folder)

        var nextRun = core.lastSessionPackages()
        let changes = await core.packagesSinceLastSession(in: await core.library(), comparedWith: &nextRun)
        #expect(changes.new == [.workshop(3333333333)])
        #expect(changes.updated == [updated.id])
        var runAfter = core.lastSessionPackages()
        #expect(await core.packagesSinceLastSession(in: await core.library(), comparedWith: &runAfter).isEmpty)
    }

    @Test("lists a package Steam adds while the app runs without a restart, compared with what the run started with")
    func packagesAddedWhileRunning() async throws {
        let copy = try TemporaryFixtures()
        var roots = copy.roots
        roots.appStorage = copy.url("AppStorage")
        let core = Core.open(roots: roots, processProbe: FakeProcessProbe())

        var run = core.lastSessionPackages()
        #expect(await core.packagesSinceLastSession(in: await core.library(), comparedWith: &run).isEmpty)
        try copy.write("new", to: "\(Self.workshop)/3333333333/New.crp")
        #expect(await core.packagesSinceLastSession(in: await core.library(), comparedWith: &run).new == [.workshop(3333333333)])
        // A later read still lists the first, since it compares with the start, not the last read.
        try copy.write("new", to: "\(Self.workshop)/4444444444/New.crp")
        let later = await core.packagesSinceLastSession(in: await core.library(), comparedWith: &run)
        #expect(later.new == [.workshop(3333333333), .workshop(4444444444)])

        // The next run finds both recorded.
        var nextRun = core.lastSessionPackages()
        #expect(await core.packagesSinceLastSession(in: await core.library(), comparedWith: &nextRun).isEmpty)
    }

    @Test("finds every copy of the Companion mod and the Load Order Tool's mods by their main DLL")
    func companionModCopies() async throws {
        let copy = try TemporaryFixtures()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe())
        #expect(core.companionModCopies(in: await core.library()) == [.workshop(2881031511)])

        try copy.write("", to: "GameData/Addons/Mods/LoadOrder/LOADORDERMOD.dll")
        #expect(core.companionModCopies(in: await core.library()).count == 2)
    }
}
