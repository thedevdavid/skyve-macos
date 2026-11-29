import Observation
import SkyveCore

/// The Mods and Assets sections' tables, kept for the whole run so each keeps its search,
/// filter, sort order and selection while another section shows.
///
/// The rows follow the library and the playsets ``AppModel`` reads: they are rebuilt when either
/// changes, matched against the **Current playset**, or the **Game-side files** before the
/// playsets are read. Nothing runs on a timer.
@Observable
final class LibraryTables {
    /// The **Mods** table.
    let mods = RowList<ModRow>(sortOrder: LibrarySortSetting.mods.saved())
    /// The **Assets** table.
    let assets = RowList<AssetRow>(sortOrder: LibrarySortSetting.assets.saved())

    /// Follows the model's library and playsets until the calling task is cancelled.
    func run(following model: AppModel) async {
        for await (library, playsets) in Observations({ (model.library, model.playsets) }) {
            guard let library else { continue }
            let membership = PlaysetMembership(playsets?.current)
            mods.show(library.packages.compactMap { ModRow($0, in: membership) })
            assets.show(library.packages.flatMap { AssetRow.rows(for: $0, in: membership) })
        }
    }
}
