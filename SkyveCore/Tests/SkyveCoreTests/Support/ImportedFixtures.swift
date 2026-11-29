import FixtureSupport
import Foundation
import SkyveCore
import Testing

/// A copy of the committed fixtures with an app storage folder inside it.
final class ImportedFixtures {
    let copy: TemporaryFixtures
    let roots: Roots
    let core: Core

    init(skyveRunning: Bool = false, copy: TemporaryFixtures? = nil) throws {
        self.copy = try copy ?? TemporaryFixtures()
        var roots = self.copy.roots
        roots.appStorage = self.copy.url("AppStorage")
        self.roots = roots
        core = Core.open(roots: roots, processProbe: FakeProcessProbe(skyveRunning: skyveRunning))
    }

    /// Fixtures whose snapshot is already imported.
    static func imported() throws -> ImportedFixtures {
        let fixtures = try ImportedFixtures()
        try fixtures.core.importCompatibilitySnapshot(now: CompatibilityTests.importDate)
        return fixtures
    }

    /// Adds a Workshop folder holding one placeholder asset, so the item is installed and in use.
    func install(_ id: WorkshopID) throws {
        try copy.write("placeholder", to: "\(FixtureLayout.workshop)/\(id)/Item.crp")
    }
}

extension TemporaryFixtures {
    /// The imported copy of the Compatibility snapshot in the copy's own app storage.
    static let importedCatalogue = "AppStorage/Compatibility/Snapshot/CompatibilityDataCache.json"

    /// Edits one package's entry in the imported copy of the Compatibility snapshot, to plant
    /// a requirement or a status the fixtures don't hold. Tests edit this copy, never the
    /// bottle's catalogue.
    func editImportedSnapshot(_ id: UInt64, _ edit: (inout [String: Any]) -> Void) throws {
        let url = url(Self.importedCatalogue)
        var data = try Data(contentsOf: url)
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        var catalogue = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var packages = try #require(catalogue["Packages"] as? [[String: Any]])
        let index = try #require(packages.firstIndex { ($0["SteamId"] as? NSNumber)?.uint64Value == id })
        edit(&packages[index])
        catalogue["Packages"] = packages
        try JSONSerialization.data(withJSONObject: catalogue).write(to: url)
    }

    /// The imported copy of Wine Skyve's cache of Steam's data in the copy's own app storage.
    static let importedSteamMods = "AppStorage/Compatibility/Snapshot/SteamModsCache.json"

    /// Edits one item's entry in the imported copy of Wine Skyve's Steam cache. Tests edit this
    /// copy, never the bottle's.
    func editImportedSteamMods(_ id: WorkshopID, _ edit: (inout [String: Any]) -> Void) throws {
        let url = url(Self.importedSteamMods)
        var data = try Data(contentsOf: url)
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        var cache = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var item = try #require(cache[id.description] as? [String: Any])
        edit(&item)
        cache[id.description] = item
        try JSONSerialization.data(withJSONObject: cache).write(to: url)
    }
}
