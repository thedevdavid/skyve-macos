import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Disk usage")
struct DiskUsageTests {
    @Test("splits the Game data folder into saves, addons and other, and counts the Workshop folder apart, as Skyve does")
    func splitsAsSkyve() async throws {
        let roots = try TemporaryRoots()
        try FileManager.default.createDirectory(at: roots.folder.appending(path: "GameData/Saves"), withIntermediateDirectories: true)
        try roots.write(String(repeating: "s", count: 100), to: "GameData/Saves/City.crp")
        try roots.write(String(repeating: "a", count: 20), to: "GameData/Addons/Assets/LocalAsset/Tree.crp")
        try roots.write(String(repeating: "w", count: 7), to: "Steam/steamapps/workshop/content/255710/1111111111/Mod.dll")
        try roots.write(String(repeating: "o", count: 3), to: "GameData/Skyve/ModConfig.xml")

        let usage = await Core.open(roots: roots.roots, processProbe: FakeProcessProbe()).diskUsage()

        // The empty `userGameState.cgs` adds nothing to "other".
        #expect([usage.saves, usage.addons, usage.workshop, usage.other] == [100, 20, 7, 3])
    }
}
