import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("First run")
struct FirstRunTests {
    @Test("finds the old Load Order Tool's folder and its .excluded markers, and nothing in the fixtures")
    func findsLoadOrderToolLeftovers() async throws {
        let copy = try TemporaryFixtures()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe())
        let library = await core.library()
        #expect(core.loadOrderToolLeftovers(in: library).isEmpty)

        let marked = try #require(library.packages.first { $0.mod != nil })
        try Data().write(to: marked.folder.appending(path: ".excluded"))
        try copy.write("<LoadOrderConfig />", to: "GameData/LoadOrderTwo/LoadOrderConfig.xml")

        let leftovers = core.loadOrderToolLeftovers(in: library)
        #expect(leftovers.markedPackages == [marked.id])
        #expect(leftovers.folder?.lastPathComponent == "LoadOrderTwo")
    }
}
