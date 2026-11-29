import Foundation
import SkyveCore
import Testing

extension TemporaryFixtures {
    /// Edits a playset in a temporary copy, as the player would in Skyve. The file is
    /// re-serialised, so only its contents count, not its bytes.
    func editPlayset(_ name: String, _ edit: (inout EditablePlayset) -> Void) throws {
        let url = roots.gameData.appending(path: "Skyve/Profiles/\(name).json")
        var playset = EditablePlayset(json: try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]))
        edit(&playset)
        try JSONSerialization.data(withJSONObject: playset.json, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }
}

/// A playset's JSON, with the edits the tests make.
struct EditablePlayset {
    var json: [String: Any]

    var mods: [[String: Any]] {
        get { json["Mods"] as? [[String: Any]] ?? [] }
        set { json["Mods"] = newValue }
    }

    var assets: [[String: Any]] {
        get { json["Assets"] as? [[String: Any]] ?? [] }
        set { json["Assets"] = newValue }
    }

    var excludedDLCs: [UInt32] {
        get { json["ExcludedDLCs"] as? [UInt32] ?? [] }
        set { json["ExcludedDLCs"] = newValue }
    }

    mutating func removeMod(_ relativePath: String) {
        mods.removeAll { $0["RelativePath"] as? String == relativePath }
    }

    mutating func setMod(_ relativePath: String, enabled: Bool) {
        mods = mods.map { mod in
            var mod = mod
            if mod["RelativePath"] as? String == relativePath { mod["Enabled"] = enabled }
            return mod
        }
    }

    mutating func removeAsset(_ relativePath: String) {
        assets.removeAll { $0["RelativePath"] as? String == relativePath }
    }
}
