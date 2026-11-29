#if DEBUG
import AppKit
import SkyveCore

/// A Debug-only run that does what Save Log Bundle… does after the save panel, to a path given
/// on the command line, then quits. It checks the app's own wiring, from ``AppSetup`` to the
/// saved zip, with no panel, no screen tools and nothing else running: the app's model never
/// starts, so it reaches no network.
///
/// Launch argument `-SkyveSaveLogBundle <file>`, with `-SkyveFixtures <folder>` to bundle a
/// fixtures copy's logs. It prints `saved <path>` and exits 0, or prints the failure and exits 1.
struct LogBundleSaveRun: Sendable {
    var destination: URL

    static let requested: LogBundleSaveRun? = UserDefaults.standard.string(forKey: "SkyveSaveLogBundle").map {
        LogBundleSaveRun(destination: URL(filePath: $0))
    }

    func run(core: Core) async {
        do throws(ExportFailure) {
            try await core.saveLogBundle(to: destination)
            print("saved \(destination.path(percentEncoded: false))")
            exit(0)
        } catch {
            print("save failed: \(error.description)")
            exit(1)
        }
    }
}
#endif
