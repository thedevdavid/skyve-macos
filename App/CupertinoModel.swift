import Observation
import SkyveCore

/// The **Cupertino report** from Cupertino's last game session, which the Cupertino section and
/// the menu bar's status line both show.
///
/// One model per run, read when the app starts and again each time ``Core/changes()`` reports
/// ``Change/cupertino``, so the menu bar stays current with the section closed.
@Observable
final class CupertinoModel {
    let core: Core

    private(set) var cupertino: Cupertino?

    private init(core: Core) {
        self.core = core
    }

    private static var models: [Roots: CupertinoModel] = [:]

    /// The one model for the core's roots, kept for the whole run.
    static func shared(for core: Core) -> CupertinoModel {
        if let model = models[core.roots] { return model }
        let model = CupertinoModel(core: core)
        models[core.roots] = model
        return model
    }

    /// Reads the report, then rereads it on each change to it, until the calling task is
    /// cancelled.
    func run() async {
        // Subscribe before the first read, so a change during it is not missed.
        let changes = core.changes()
        await reload()
        for await batch in changes where batch.contains(.cupertino) || batch.contains(.rescanAll) {
            await reload()
        }
    }

    /// Reads the report again, replacing it only when it differs.
    func reload() async {
        let fresh = await core.cupertino()
        if fresh != cupertino { cupertino = fresh }
    }
}
