/// What a **Playset** includes and enables of the installed **Mods** and **Assets**, matched
/// once so each lookup is quick. With no playset, the **Game-side files** say.
public struct PlaysetMembership: Sendable, Equatable {
    private struct Entries: Sendable, Equatable {
        /// The packages whose **Mod** the playset has an entry for.
        var mods: Set<Package.ID>
        /// The subset of ``mods`` the playset stores as **Enabled**.
        var enabledMods: Set<Package.ID>
        /// The matched assets' game paths, lowercased, as ``Playset/leftOut(of:)`` matches them.
        var assetGamePaths: Set<String>
    }

    private let entries: Entries?

    /// The playset's entries, or the **Game-side files**' state when `playset` is `nil`, such as
    /// with no **Current playset** or before the playsets are read.
    public init(_ playset: Playset?) {
        entries = playset.map { playset in
            Entries(
                mods: Set(playset.mods.compactMap(\.package)),
                enabledMods: Set(playset.mods.filter(\.isEnabled).compactMap(\.package)),
                assetGamePaths: Set(playset.assets.compactMap { $0.gamePath?.lowercased() })
            )
        }
    }

    /// Whether the package's **Mod** is **Included**.
    public func includesMod(of package: Package) -> Bool {
        entries.map { $0.mods.contains(package.id) } ?? package.modState?.isIncluded ?? true
    }

    /// Whether the package's **Mod** is **Enabled**.
    public func enablesMod(of package: Package) -> Bool {
        entries.map { $0.enabledMods.contains(package.id) } ?? (package.modState?.enabled == .enabled)
    }

    /// Whether the **Asset** is **Included**.
    public func includes(_ asset: Asset) -> Bool {
        entries.map { $0.assetGamePaths.contains(asset.gamePath.lowercased()) } ?? asset.isIncluded
    }

    /// Whether the playset has an entry for the installed package's **Mod**; never with no playset.
    public func hasModEntry(for package: Package.ID) -> Bool {
        entries?.mods.contains(package) ?? false
    }

    /// Whether the playset has an entry for the installed **Asset** at this game path
    /// (``Asset/gamePath``); never with no playset.
    public func hasAssetEntry(atGamePath gamePath: String) -> Bool {
        entries?.assetGamePaths.contains(gamePath.lowercased()) ?? false
    }
}
