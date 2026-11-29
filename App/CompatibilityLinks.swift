import SkyveCore
import SwiftUI

/// Shows an installed **Package** in the Mods table, or in the Assets table when it has no
/// **Mod**, selected with its search and filters cleared so its row is there.
struct ShowPackageAction {
    let model: AppModel
    let tables: LibraryTables
    let router: AppRouter

    func callAsFunction(_ id: Package.ID) {
        guard let package = model.library?.package(id) else { return }
        if package.mod != nil {
            tables.mods.searchText = ""
            tables.mods.filter = LibraryFilter()
            tables.mods.selection = [id]
            router.showsLoadOrder = false
            router.show(.mods)
        } else if let asset = package.assets.first {
            tables.assets.searchText = ""
            tables.assets.filter = LibraryFilter()
            tables.assets.selection = [asset.path]
            router.show(.assets)
        }
    }
}

extension EnvironmentValues {
    /// Shows a package from a **Compatibility report** item; `nil` outside the main window.
    @Entry var showPackage: ShowPackageAction?
}

/// A DLC's page in Steam's store, which a report item naming a missing DLC opens: in Steam, or
/// with the Open Links in Browser setting on, in the web browser.
func dlcStorePageURL(_ id: UInt32) -> URL {
    OpenLinksInBrowserSetting.isOn ? URL(string: "https://store.steampowered.com/app/\(id)")! : URL(string: "steam://store/\(id)")!
}

/// The Workshop items and DLCs a report item names, as links: an installed item shows its
/// package, one that isn't installed opens its Workshop page, and a DLC opens its store page.
struct CompatibilityItemLinks: View {
    let related: [RelatedItem]
    let dlcs: [RequiredDLC]
    @Environment(\.showPackage) private var showPackage
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading) {
            ForEach(related, id: \.self) { item in
                if let package = item.package, let showPackage {
                    Button(item.displayName) { showPackage(package) }
                        .help("Shows this package")
                } else {
                    Button(item.isInstalled ? item.displayName : "\(item.displayName) (not installed)") {
                        openURL(workshopPageURL(item.id))
                    }
                    .help("Opens the item's page in Steam")
                }
            }
            ForEach(dlcs, id: \.self) { dlc in
                Button(dlc.displayName) { openURL(dlcStorePageURL(dlc.id)) }
                    .help("Opens the DLC's page in Steam's store")
            }
        }
        .buttonStyle(.link)
        .font(.callout)
    }
}
