import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Library")
struct LibraryTests {
    let core = Core.open(roots: FixtureLayout.roots(in: FixtureLayout.committedFolder), processProbe: FakeProcessProbe())

    @Test("reads each mod's name and version from its assembly", arguments: [
        (WorkshopID(2040656402), "CitiesHarmony", "1.0.8382.20803"),
        (WorkshopID(2041457644), "PatchLoaderMod", "2.2.0.36265"),
        (WorkshopID(2881031511), "SkyveMod", "4.0.0.0"),
        (WorkshopID(2060000000), "SampleErrorMod", "1.0.0.0"),
        (WorkshopID(841000000), "SampleMapMod", "4.4.7.0"),
        (WorkshopID(2810000000), "SampleTransferMod", "3.1.41.22779"),
    ])
    func modVersions(id: WorkshopID, name: String, version: String) async throws {
        let mod = try #require(await core.library().package(.workshop(id))?.mod)

        #expect(mod.name == name)
        #expect(mod.version?.description == version)
    }

    @Test("takes a mod's name and version from the DLL that implements IUserMod, not the first assembly")
    func mainDLLIsTheUserMod() async throws {
        let mod = try #require(await core.library().package(.workshop(2881031511))?.mod)
        let library = try #require(mod.dlls.first { $0.relativePath == "CitiesHarmony.API.dll" })

        #expect(library.version?.description == "2.0.0.0")
        #expect(!library.isUserMod)
        #expect(mod.mainDLL == "SkyveMod.dll")
        #expect(mod.version?.description == "4.0.0.0")
    }

    @Test("shows no version for a DLL that is not a readable .NET assembly")
    func unreadableDLLHasNoVersion() async throws {
        let fixtures = try TemporaryFixtures()
        let dll = "\(FixtureLayout.workshop)/2060000000/SampleErrorMod.dll"
        try Data(contentsOf: fixtures.url(dll)).prefix(300).write(to: fixtures.url(dll))

        let library = await Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe()).library()
        let mod = try #require(library.package(.workshop(2060000000))?.mod)

        #expect(mod.dlls.allSatisfy { $0.version == nil && $0.assemblyName == nil })
        #expect(mod.version == nil)
    }

    @Test("lists nothing, without failing, when every folder is missing")
    func emptyRoots() async throws {
        let fixtures = try TemporaryFixtures()
        try fixtures.remove(FixtureLayout.steam)
        try fixtures.remove(FixtureLayout.gameData)

        let library = await Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe()).library()

        #expect(library.packages.isEmpty)
        #expect(library.workshopRecord == nil)
    }

    // MARK: Search

    @Test("reads the search as Skyve does: commas between any-of terms, + for a term that must match, - for one that mustn't", arguments: [
        ("", ["Road Planner", "Nudge It", "42-Plots", "Café Rooms"]),
        ("road planner", ["Road Planner"]),
        ("nudge, rooms", ["Nudge It", "Café Rooms"]),
        ("a +road", ["Road Planner"]),
        ("-it", ["Road Planner", "42-Plots", "Café Rooms"]),
        ("t -road, -rooms", ["Nudge It", "42-Plots"]),
        // A hyphen inside a word is part of the term; after a space it excludes.
        ("42-PLOTS", ["42-Plots"]),
        ("42 -plots", []),
        ("cafe", ["Café Rooms"]),
        ("https://steamcommunity.com/sharedfiles/filedetails/?id=1810000000", ["Nudge It"]),
    ])
    func search(query: String, expected: [String]) {
        let rows = ["Road Planner\n581000000", "Nudge It\n1810000000", "42-Plots\n2310000000", "Café Rooms\n2863000000"]
        let search = LibrarySearch(query)

        #expect(rows.filter(search.matches).map { String($0.prefix { $0 != "\n" }) } == expected)
    }

    // MARK: Moving to the Trash

    static let localAssets = "GameData/Addons/Assets"

    @Test("moves a Workshop package's folder, a local mod's folder, one asset of a local package or local mod, and a loose asset to the Trash")
    func trashPackagesAndLocalAssets() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("a", to: "\(Self.localAssets)/Pack/One.crp")
        try copy.write("b", to: "\(Self.localAssets)/Pack/Two.crp")
        try copy.write("c", to: "\(Self.localAssets)/Loose.crp")
        try copy.write("d", to: "GameData/Addons/Mods/Cupertino/Extra.crp")
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let library = await core.library()
        let localMod = try #require(library.packages.first { $0.source == .localMods && $0.relativePath == "AlphaLocalMod" })
        let pack = try #require(library.packages.first { $0.relativePath == "Pack" })
        let one = try #require(pack.assets.first { $0.fileName == "One.crp" })
        let loose = try #require(library.packages.first { $0.relativePath == "Loose.crp" })
        let extra = try #require(library.packages.first { $0.relativePath == "Cupertino" }?.assets.first { $0.fileName == "Extra.crp" })
        let trash = try FakeTrash()

        let outcome = try await core.moveToTrash(
            [.package(.workshop(841000000)), .package(localMod.id), .localAsset(path: one.path), .localAsset(path: loose.assets[0].path), .localAsset(path: extra.path)],
            trash: trash
        )

        #expect(outcome.failed.isEmpty)
        #expect(outcome.moved.map(\.original.lastPathComponent) == ["841000000", "AlphaLocalMod", "One.crp", "Loose.crp", "Extra.crp"])
        #expect(!exists(copy, "Steam/steamapps/workshop/content/255710/841000000"))
        #expect(!exists(copy, "GameData/Addons/Mods/AlphaLocalMod"))
        #expect(!exists(copy, "\(Self.localAssets)/Pack/One.crp"))
        #expect(exists(copy, "\(Self.localAssets)/Pack/Two.crp"))
        #expect(!exists(copy, "\(Self.localAssets)/Loose.crp"))
        #expect(!exists(copy, "GameData/Addons/Mods/Cupertino/Extra.crp"))
        #expect(exists(copy, "GameData/Addons/Mods/Cupertino"))
    }

    @Test("never moves a required mod, the game's own mods, a Workshop asset by itself, an asset in a linked folder elsewhere or what isn't installed")
    func trashKeepsWhatMustStay() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("x", to: "Elsewhere/Linked/Outside.crp")
        try FileManager.default.createDirectory(at: copy.url(Self.localAssets), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: copy.url("\(Self.localAssets)/Linked"), withDestinationURL: copy.url("Elsewhere/Linked"))
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let library = await core.library()
        let gameMod = try #require(library.packages.first { $0.source == .gameMods })
        let workshopAsset = try #require(library.package(.workshop(1330000000))?.assets.first)
        let trash = try FakeTrash()
        let before = try FolderSnapshot(copy.folder)

        let outcome = try await core.moveToTrash(
            [.package(.workshop(2881031511)), .package(.workshop(2040656402)), .package(gameMod.id),
             .localAsset(path: workshopAsset.path), .package(.workshop(1234567890)),
             .localAsset(path: copy.url("\(Self.localAssets)/Linked/Outside.crp").path(percentEncoded: false))],
            trash: trash
        )

        #expect(outcome.moved.isEmpty)
        #expect(outcome.failed.count == 6)
        #expect(outcome.failed.last?.reason == "no local asset is installed there")
        #expect(trash.moved.isEmpty)
        #expect(try FolderSnapshot(copy.folder) == before)
    }

    @Test("moves nothing in Read-only mode or while Skyve.exe or the game runs", arguments: [
        (WritePolicy.refusing, FakeProcessProbe(), WriteFailure.refused(.readOnlyModeOn)),
        (.allowing, FakeProcessProbe(skyveRunning: true), .refused(.skyveRunning)),
        (.allowing, FakeProcessProbe(gameRunning: true), .gameRunning),
    ])
    func trashRefuses(policy: WritePolicy, probe: FakeProcessProbe, failure: WriteFailure) async throws {
        let copy = try TemporaryFixtures()
        let trash = try FakeTrash()
        let before = try FolderSnapshot(copy.folder)
        let core = Core.open(roots: copy.roots, processProbe: probe, writePolicy: policy)

        await #expect(throws: failure) { try await core.moveToTrash([.package(.workshop(841000000))], trash: trash) }
        #expect(trash.moved.isEmpty)
        #expect(try FolderSnapshot(copy.folder) == before)
    }

    private func exists(_ copy: TemporaryFixtures, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: copy.url(path).path(percentEncoded: false))
    }
}
