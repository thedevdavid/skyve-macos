import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Discovery")
struct DiscoveryTests {

    @Test("warns when the Companion mod is not installed")
    func warnsAboutMissingCompanionMod() async throws {
        let fixtures = try TemporaryFixtures()
        try fixtures.remove("\(FixtureLayout.workshop)/2881031511")

        let discovery = await Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe()).discovery()

        #expect(discovery.problems == [.companionModMissing])
    }

    @Test("finds the game in a Steam library outside the default location")
    func findsGameInAnotherLibrary() async throws {
        let fixtures = try TemporaryFixtures()
        let library = "Volumes/Games/SteamLibrary"
        try fixtures.move(FixtureLayout.gameInstall, to: "\(library)/steamapps/common/Cities_Skylines")
        try fixtures.move(FixtureLayout.workshop, to: "\(library)/steamapps/workshop/content/255710")
        let libraryPath = fixtures.url(library).path(percentEncoded: false)
        let vdf = "\(FixtureLayout.steam)/steamapps/libraryfolders.vdf"
        try fixtures.write(
            try fixtures.read(vdf).replacingOccurrences(
                of: "\n}",
                with: "\t\"1\"\n\t{\n\t\t\"path\"\t\t\"\(libraryPath)\"\n\t\t\"apps\"\n\t\t{\n\t\t\t\"255710\"\t\t\"1\"\n\t\t}\n\t}\n}"
            ),
            to: vdf
        )

        let roots = fixtures.roots.locatingGame()
        let discovery = await Core.open(roots: roots, processProbe: FakeProcessProbe()).discovery()

        #expect(discovery.location(.gameInstall)?.url.path(percentEncoded: false) == "\(libraryPath)/steamapps/common/Cities_Skylines/")
        #expect(discovery.location(.workshop)?.url.path(percentEncoded: false) == "\(libraryPath)/steamapps/workshop/content/255710/")
        #expect(discovery.location(.steam)?.url == fixtures.roots.steam)
        #expect(discovery.problems.isEmpty)
    }

    @Test("finds the game in Steam's own library")
    func findsGameInSteamsOwnLibrary() async {
        let fixtureRoots = FixtureLayout.roots(in: FixtureLayout.committedFolder)
        let roots = fixtureRoots.locatingGame()
        let discovery = await Core.open(roots: roots, processProbe: FakeProcessProbe()).discovery()

        #expect(discovery.location(.gameInstall)?.url.standardizedFileURL == fixtureRoots.gameInstall.standardizedFileURL)
        #expect(discovery.location(.workshop)?.url.standardizedFileURL == fixtureRoots.workshop.standardizedFileURL)
        #expect(discovery.problems.isEmpty)
    }

    @Test("uses the folders the player chose, with the Workshop folder beside the chosen game install, as Skyve does")
    func usesChosenFolders() async throws {
        let fixtures = try TemporaryFixtures()
        let library = "Volumes/Games/SteamLibrary"
        try fixtures.move(FixtureLayout.gameInstall, to: "\(library)/steamapps/common/Cities_Skylines")
        try fixtures.move(FixtureLayout.workshop, to: "\(library)/steamapps/workshop/content/255710")
        try fixtures.move(FixtureLayout.gameData, to: "Elsewhere/Cities_Skylines")
        let libraryPath = fixtures.url(library).path(percentEncoded: false)

        // libraryfolders.vdf doesn't list the library: only the choice finds it.
        let roots = fixtures.roots.overriding(FolderOverrides(
            gameInstall: fixtures.url("\(library)/steamapps/common/Cities_Skylines"),
            gameData: fixtures.url("Elsewhere/Cities_Skylines")
        ))
        let discovery = await Core.open(roots: roots, processProbe: FakeProcessProbe()).discovery()

        #expect(discovery.location(.workshop)?.url.path(percentEncoded: false) == "\(libraryPath)/steamapps/workshop/content/255710/")
        #expect(discovery.location(.gameData)?.url == fixtures.url("Elsewhere/Cities_Skylines"))
        #expect(discovery.problems.isEmpty)
        // No choice keeps what discovery finds.
        #expect(fixtures.roots.overriding(FolderOverrides()) == fixtures.roots.locatingGame())
    }
}
