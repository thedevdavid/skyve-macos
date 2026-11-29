import FixtureSupport
import Foundation
import Testing

@Suite("Committed fixtures")
struct CommittedFixturesTests {
    static let folder = FixtureLayout.committedFolder

    @Test("contain no real username, home path or Steam id")
    func containNothingPersonal() throws {
        let leaks = try LeakScanner(currentUsername: NSUserName(), retiredItems: .committedFixtures).scan(folder: Self.folder)
        #expect(leaks.isEmpty, "\(leaks.map(\.description).joined(separator: "\n"))")
    }
}
