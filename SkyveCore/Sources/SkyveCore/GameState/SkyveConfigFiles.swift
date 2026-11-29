import Foundation

/// `ModConfig.xml`: each **Mod** folder's `Excluded` flag and load order.
package struct ModConfig: Sendable, Equatable {
    package struct Entry: Sendable, Equatable {
        package var isExcluded: Bool
        package var loadOrder: Int32
        package var path: String

    }

    package var entries: [Entry]

    /// An empty file, as Skyve writes when there is none.
    package init() {
        entries = []
    }

    package init(document data: Data) throws {
        let root = try SerializedXML(document: data)
        entries = (root.child(named: "SavedModsInfo")?.children(named: "SavedModInfo") ?? []).map { info in
            Entry(
                isExcluded: info.child(named: "Excluded")?.text == "true",
                loadOrder: Int32(info.child(named: "LoadOrder")?.text ?? "") ?? 0,
                path: info.child(named: "Path")?.text ?? ""
            )
        }
    }

    package var document: Data {
        SerializedXML.container("ModConfig", [
            .container("SavedModsInfo", entries.map { entry in
                .container("SavedModInfo", [
                    .leaf("Excluded", entry.isExcluded ? "true" : "false"),
                    .leaf("LoadOrder", String(entry.loadOrder)),
                    .leaf("Path", entry.path),
                ])
            }),
        ]).document(lineEnding: .crlf)
    }
}

/// `AssetConfig.xml`: the full paths of excluded **Assets**, lowercased by Skyve.
package struct AssetConfig: Sendable, Equatable {
    package var excludedAssets: [String]

    package init(excludedAssets: [String] = []) {
        self.excludedAssets = excludedAssets
    }

    package init(document data: Data) throws {
        let root = try SerializedXML(document: data)
        excludedAssets = (root.child(named: "ExcludedAssets")?.children(named: "string") ?? []).map(\.text)
    }

    package var document: Data {
        SerializedXML.container("AssetConfig", [
            .container("ExcludedAssets", excludedAssets.map { .leaf("string", $0) }),
        ]).document(lineEnding: .crlf)
    }
}

/// `DlcConfig.xml`: the DLC app ids removed by the **Playset**, plus the available and owned
/// lists the game rewrites on every start.
///
/// The game writes this file with LF line endings, so it keeps the line endings it was read
/// with.
package struct DlcConfig: Sendable, Equatable {
    package var removedDLCs: [UInt32]
    package var availableDLCs: [UInt32]
    package var ownedDLCs: [UInt32]
    package var lineEnding: LineEnding

    /// An empty file, as Skyve writes when there is none.
    package init() {
        removedDLCs = []
        availableDLCs = []
        ownedDLCs = []
        lineEnding = .crlf
    }

    package init(document data: Data) throws {
        let root = try SerializedXML(document: data)
        func ids(_ name: String) -> [UInt32] {
            (root.child(named: name)?.children(named: "unsignedInt") ?? []).compactMap { UInt32($0.text) }
        }
        removedDLCs = ids("RemovedDLCs")
        availableDLCs = ids("AvailableDLCs")
        ownedDLCs = ids("OwnedDLCs")
        lineEnding = LineEnding.used(in: data)
    }

    package var document: Data {
        func list(_ name: String, _ ids: [UInt32]) -> SerializedXML {
            .container(name, ids.map { .leaf("unsignedInt", String($0)) })
        }
        return SerializedXML.container("DlcConfig", [
            list("RemovedDLCs", removedDLCs),
            list("AvailableDLCs", availableDLCs),
            list("OwnedDLCs", ownedDLCs),
        ]).document(lineEnding: lineEnding)
    }
}
