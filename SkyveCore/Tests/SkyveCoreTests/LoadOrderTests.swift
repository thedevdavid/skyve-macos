import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Load order")
struct LoadOrderTests {
    static let harmony = Package.ID.workshop(2040656402)
    static let patchLoader = Package.ID.workshop(2041457644)
    static let companionMod = Package.ID.workshop(2881031511)
    static let transferMod = Package.ID.workshop(2810000000)

    @Test("Harmony loads first and Patch Loader right after it, because the snapshot says other mods need them")
    func requiredItemsLoadFirst() async throws {
        let fixtures = try ImportedFixtures.imported()

        let order = await fixtures.core.loadOrder()

        #expect(order.hasSnapshot)
        #expect(order.mods.prefix(2).map(\.package) == [Self.harmony, Self.patchLoader])
        #expect(order.mods.map(\.position) == Array(1...order.mods.count))
    }

    @Test("mods that need nothing load as Skyve last ordered them: the game's mods, then local mods, then Workshop items, each by folder name")
    func levelModsInSkyveOrder() async throws {
        let fixtures = try ImportedFixtures.imported()

        let order = await fixtures.core.loadOrder()

        // Skyve's own copy sits higher in the recorded order for reasons only the live snapshot knows.
        let level = order.mods.filter { $0.loadsAfter.isEmpty && ![Self.harmony, Self.patchLoader, Self.companionMod].contains($0.package) }
        let recorded = level.compactMap(\.recordedLoadOrder)
        #expect(recorded.count == level.count)
        #expect(recorded == recorded.sorted(by: >))
    }

    @Test("a required item that isn't installed is met by its stand-ins, which load early in its place")
    func requiredItemStandIns() async throws {
        let fixtures = try ImportedFixtures.imported()
        let mapMod = Package.ID.workshop(841000000)
        let errorMod = Package.ID.workshop(2060000000)
        // Trade Sample Manager needing old Harmony, which Error Sample Reporting replaces, and
        // Trade Sample Controller, of which CS Sample Map is the test version.
        try fixtures.copy.editImportedSnapshot(2810000000) { entry in
            entry["Interactions"] = [["Type": 7, "Action": 0, "Packages": [2360000000, 2820000000], "Note": "", "Notification": 0]]
        }
        try fixtures.copy.editImportedSnapshot(2360000000) { entry in
            entry["Statuses"] = [["Type": 1, "Action": 6, "Packages": [2060000000], "Note": "", "Notification": 0]]
        }
        try fixtures.copy.editImportedSnapshot(841000000) { entry in
            entry["Statuses"] = [["Type": 5, "Action": 0, "Packages": [2820000000], "Note": "", "Notification": 0]]
        }
        try fixtures.copy.editPlayset("Yo") { playset in
            playset.setMod("%WORKSHOP%/841000000", enabled: true)
            playset.mods.append(["Enabled": true, "RelativePath": "%WORKSHOP%/2060000000", "SteamId": 2060000000])
        }

        let order = await fixtures.core.loadOrder()

        #expect(Set(order.mods.prefix(4).map(\.package)) == [Self.harmony, Self.patchLoader, mapMod, errorMod])
        #expect(order.mods.first { $0.package == Self.transferMod }?.requires == [errorMod, mapMod])
        #expect(!order.problems.contains { $0.mod == Self.transferMod })
    }

    @Test("mods that require each other in a cycle still get an order, each listed once")
    func requirementCycle() async throws {
        let fixtures = try ImportedFixtures.imported()
        // Harmony and Patch Loader each requiring the other and Skyve's mod, and Skyve's mod both of them.
        for id: UInt64 in [2040656402, 2041457644] {
            let others = [2040656402, 2041457644, 2881031511].filter { $0 != id }
            try fixtures.copy.editImportedSnapshot(id) { entry in
                entry["Interactions"] = [["Type": 7, "Action": 0, "Packages": others, "Note": "", "Notification": 0]]
            }
        }

        let order = await fixtures.core.loadOrder()

        #expect(Set(order.mods.map(\.package)).count == order.mods.count)
        #expect(order.mods.prefix(3).map(\.package).contains(Self.companionMod))
    }

    @Test("a mod in the Current playset whose required item isn't installed is a problem")
    func missingRequiredItem() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.copy.remove("\(FixtureLayout.workshop)/2040656402")

        let order = await fixtures.core.loadOrder()

        let missing = order.problems.compactMap { problem -> (Package.ID, RelatedItem)? in
            guard case .missingRequiredItem(let mod, let required) = problem else { return nil }
            return (mod, required)
        }
        #expect(missing.contains { $0.0 == Self.transferMod && $0.1.id == 2040656402 && !$0.1.isInstalled })
        #expect(missing.contains { $0.0 == Self.companionMod && $0.1.id == 2040656402 })
    }

    @Test("a required asset pack the Current playset doesn't use is a problem, and it is installed")
    func requiredAssetPackLeftOut() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.copy.editImportedSnapshot(2810000000) { entry in
            entry["Interactions"] = [["Type": 7, "Action": 0, "Packages": [2040656402, 1330000000], "Note": "", "Notification": 0]]
        }
        try fixtures.copy.editPlayset("Yo") { playset in
            playset.assets.removeAll { ($0["RelativePath"] as? String)?.hasPrefix("%WORKSHOP%/1330000000/") == true }
        }

        let order = await fixtures.core.loadOrder()

        #expect(order.problems.count == 1)
        guard case .missingRequiredItem(let mod, let required)? = order.problems.first else { return }
        #expect(mod == Self.transferMod)
        #expect(required.id == 1330000000)
        #expect(required.isInstalled)
    }

    @Test("Required mods count as in use whatever the playset says, since an Apply forces them on")
    func requiredModsAlwaysInUse() async throws {
        let fixtures = try ImportedFixtures.imported()
        try fixtures.copy.editPlayset("Yo") { $0.removeMod("%WORKSHOP%/2040656402") }

        let order = await fixtures.core.loadOrder()

        #expect(order.problems == [])
    }

    @Test("a mod Skyve's recorded order loads before an item it must load after is a problem")
    func loadsTooEarly() async throws {
        let fixtures = try ImportedFixtures.imported()
        let modConfig = "GameData/Skyve/ModConfig.xml"
        let text = try fixtures.copy.read(modConfig)
        try fixtures.copy.write(text.replacingOccurrences(of: "<LoadOrder>111</LoadOrder>", with: "<LoadOrder>200</LoadOrder>"), to: modConfig)

        let order = await fixtures.core.loadOrder()

        #expect(order.problems == [.loadsTooEarly(mod: Self.patchLoader, mustLoadAfter: Self.harmony)])
    }

    @Test("a mod that only requires an item may load before it, as Skyve orders it")
    func requiredItemMayLoadLater() async throws {
        let fixtures = try ImportedFixtures.imported()
        let modConfig = "GameData/Skyve/ModConfig.xml"
        let text = try fixtures.copy.read(modConfig)
        try fixtures.copy.write(text.replacingOccurrences(of: "<LoadOrder>51</LoadOrder>", with: "<LoadOrder>200</LoadOrder>"), to: modConfig)

        let order = await fixtures.core.loadOrder()

        #expect(order.problems == [])
    }
}
