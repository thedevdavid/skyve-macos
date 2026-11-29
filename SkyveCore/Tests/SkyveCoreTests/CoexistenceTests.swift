import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Coexistence")
struct CoexistenceTests {
    let roots = FixtureLayout.roots(in: FixtureLayout.committedFolder)

    @Test("stays in Read-only mode, naming Skyve.exe as the reason while it runs", arguments: [
        (false, ReadOnlyReason.readOnlyModeOn),
        (true, .skyveRunning),
    ])
    func readOnlyReason(skyveRunning: Bool, reason: ReadOnlyReason) async {
        let core = Core.open(roots: roots, processProbe: FakeProcessProbe(skyveRunning: skyveRunning))
        #expect(await core.coexistence().readOnlyReason == reason)
    }

    @Test("updates the Read-only mode reason when Skyve.exe starts and quits")
    func reasonFollowsProbe() async {
        let probe = FakeProcessProbe()
        let core = Core.open(roots: roots, processProbe: probe)
        let startUpdates = core.coexistenceUpdates()
        let started = Task { await firstElement(of: startUpdates) { $0.readOnlyReason == .skyveRunning } }
        await Task.yield()
        probe.set(gameRunning: false, skyveRunning: true)
        #expect(await started.value?.processes.isSkyveRunning == true)

        let quitUpdates = core.coexistenceUpdates()
        let quit = Task { await firstElement(of: quitUpdates) { !$0.processes.isSkyveRunning } }
        await Task.yield()
        probe.set(gameRunning: false, skyveRunning: false)
        #expect(await quit.value?.processes.isSkyveRunning == false)
    }

    @Test("notices a silent Skyve.exe start when the Skyve folder changes")
    func silentSkyveStart() async throws {
        let temporary = try TemporaryRoots()
        let probe = FakeProcessProbe()
        let core = Core.open(roots: temporary.roots, processProbe: probe)
        let updates = core.coexistenceUpdates()
        // The stream's first update, before Skyve.exe starts, so the start below is one the
        // probe is never told about.
        #expect(await firstElement(of: updates) { _ in true }?.processes.isSkyveRunning == false)
        probe.set(gameRunning: false, skyveRunning: true, notify: false)
        let started = try await firstElement(of: updates, touching: { try temporary.write("Default", to: "GameData/Skyve/CurrentPlayset") }) { $0.processes.isSkyveRunning }

        #expect(started?.readOnlyReason == .skyveRunning)

        let quit = Task { await firstElement(of: updates) { !$0.processes.isSkyveRunning } }
        try await Task.sleep(for: .milliseconds(100))
        probe.set(gameRunning: false, skyveRunning: false)
        #expect(await quit.value?.readOnlyReason == .readOnlyModeOn)
    }

    @Test("sees Skyve.exe running under Wine on this Mac")
    func realProbeSeesSkyve() async throws {
        // The one test that reads the real process table, as #7 asks. A copy of `sh` named
        // `wineloader`, whose `$0` is a Wine-style `Skyve.exe` path, stands in for Wine's
        // Skyve.exe. It passes whether or not the real Skyve.exe is running too.
        let folder = FileManager.default.temporaryDirectory.appending(path: "skyve-macos-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let wineloader = folder.appending(path: "wineloader")
        try FileManager.default.copyItem(at: URL(filePath: "/bin/sh"), to: wineloader)

        let standIn = Process()
        standIn.executableURL = wineloader
        standIn.arguments = ["-c", "sleep 30; :", "Z:\\Skyve\\App\\Skyve.exe"]
        try standIn.run()
        defer { standIn.terminate() }

        let core = Core.open(roots: roots, processProbe: SystemProcessProbe())
        let coexistence = await core.coexistence()
        #expect(coexistence.processes.isSkyveRunning)
        #expect(coexistence.readOnlyReason == .skyveRunning)
    }
}
