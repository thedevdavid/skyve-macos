import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Cupertino report")
struct CupertinoTests {
    static let reportPath = "GameData/Cupertino/report.json"

    func cupertino(in roots: Roots = FixtureLayout.roots(in: FixtureLayout.committedFolder)) async -> Cupertino {
        await Core.open(roots: roots, processProbe: FakeProcessProbe()).cupertino()
    }

    /// The committed report with `edit` applied to its text, in a private copy of the fixtures.
    func cupertino(editing edit: (String) -> String) async throws -> Cupertino {
        let copy = try TemporaryFixtures()
        try copy.write(edit(copy.read(Self.reportPath)), to: Self.reportPath)
        return await cupertino(in: copy.roots)
    }

    func report(_ cupertino: Cupertino) throws -> CupertinoReport {
        if case .report(let report) = cupertino.report { return report }
        return try #require(nil as CupertinoReport?, "expected a report, got \(cupertino.report)")
    }

    // MARK: Reading

    // MARK: Tolerance

    @Test("reads a report with fields and states this app doesn't know yet, null values, and entries of the wrong shape")
    func toleratesUnknownFields() async throws {
        let cupertino = try await cupertino { text in
            text
                .replacing(#""schema": 1,"#, with: #""schema": 2, "writtenBy": {"build": [1, 2]}, "#)
                .replacing(
                    #"{"id": "sample.fix-03", "state": "Skipped""#,
                    with: #"{"id": "sample.fix-03", "evidence": "x", "state": "Quarantined""#
                )
                .replacing(
                    #"{"check": "scan.winforms", "status": "Pass""#,
                    with: #"{"check": "scan.winforms", "status": "Info""#
                )
                .replacing(#""playset": "Yo""#, with: #""playset": null"#)
                .replacing(
                    #""reason": "safe mode: previous session ended abnormally with fixes active"}"#,
                    with: #""reason": null}"#
                )
                .replacing(#""fixes": ["#, with: #""fixes": [42, {"state": "Applied"},"#)
                .replacing(#""issues": ["#, with: #""issues": ["oops","#)
        }
        let report = try report(cupertino)
        #expect(report.schema == 2)
        #expect(report.isNewerSchema)
        #expect(report.fixes.count == 26)
        #expect(report.fixes.first { $0.id == "sample.fix-03" }?.state == .other("Quarantined"))
        #expect(report.checks.first { $0.name == "scan.winforms" }?.status == .other("Info"))
        #expect(report.warnings.count == 4)
        #expect(report.checks.count == 17)
        #expect(report.playset == nil)
        #expect(report.fixes.allSatisfy { $0.reason == nil })
    }

    @Test("says the report can't be read when it isn't JSON")
    func unreadable() async throws {
        let cupertino = try await cupertino { text in String(text.prefix(200)) }
        guard case .unreadable = cupertino.report else {
            Issue.record("expected unreadable, got \(cupertino.report)")
            return
        }
        }

    // MARK: Fix catalog

    static let dllPath = "GameData/Addons/Mods/Cupertino/Cupertino.dll"

    @Test("describes the report's fixes and mod advisories from the installed Cupertino's fix catalog")
    func fixCatalog() async throws {
        let cupertino = await cupertino()
        let catalog = try #require(cupertino.fixCatalog)
        let report = try report(cupertino)
        func fix(_ id: String) throws -> CupertinoFixCatalog.Entry? {
            catalog.entry(for: try #require(report.fixes.first { $0.id == id }))
        }

        let fix01 = try fix("sample.fix-01")
        #expect(fix01?.title == "Sample fix 01")
        #expect(fix01?.description != nil)
        #expect(fix01?.severity == .major)
        #expect(fix01?.targetWorkshopIDs == [2_060_000_000])
        #expect(fix01?.evidence?.scheme == "https")
        #expect(try fix("sample.fix-03")?.targetWorkshopIDs == [841_000_000, 2_060_000_000])
        #expect(try fix("sample.fix-07")?.severity == .other("cosmetic"))

        // An entry with only an id and a title, and an evidence note that isn't a web link.
        let fix06 = try fix("sample.fix-06")
        #expect(fix06 != nil)
        #expect(fix06?.description == nil)
        #expect(fix06?.severity == nil)
        #expect(fix06?.targetWorkshopIDs == [])
        #expect(try fix("sample.fix-05")?.evidence == nil)

        // The report names a fix the catalog doesn't list: it keeps its row, with its id alone.
        #expect(report.fixes.count == 26)
        #expect(try fix("sample.fix-26") == nil)

        let advisories = report.checks.filter(\.isModAdvisory)
        #expect(advisories.count == 9)
        #expect(catalog.entry(for: advisories[0])?.targetWorkshopIDs == [2_810_000_000])
        #expect(catalog.entry(for: advisories[0])?.severity == .major)
        #expect(advisories.dropLast().allSatisfy { catalog.entry(for: $0) != nil })
        #expect(catalog.entry(for: advisories[8]) == nil)
        #expect(report.checks.filter { !$0.isModAdvisory }.allSatisfy { catalog.entry(for: $0) == nil })
    }

    /// Ways the installed Cupertino can fail to give a fix catalog.
    enum MissingCatalog: CaseIterable, Sendable {
        case notInstalled, notAssembly, notJSON

        func apply(to copy: TemporaryFixtures) throws {
            switch self {
            case .notInstalled:
                try copy.remove("GameData/Addons/Mods/Cupertino")
            case .notAssembly:
                try copy.write("placeholder", to: CupertinoTests.dllPath)
            case .notJSON:
                var dll = try Data(contentsOf: copy.url(CupertinoTests.dllPath))
                let start = try #require(dll.firstRange(of: Data("{\n  \"catalogSchemaVersion\"".utf8)))
                dll.replaceSubrange(start.lowerBound..<(start.lowerBound + 1), with: Data("<".utf8))
                try dll.write(to: copy.url(CupertinoTests.dllPath))
            }
        }
    }

    @Test(
        "shows ids alone when Cupertino isn't installed, its DLL isn't a .NET assembly, or the embedded catalog isn't JSON",
        arguments: MissingCatalog.allCases
    )
    func fixCatalogMissing(_ damage: MissingCatalog) async throws {
        let copy = try TemporaryFixtures()
        try damage.apply(to: copy)
        let cupertino = await cupertino(in: copy.roots)
        #expect(cupertino.fixCatalog == nil)
        #expect(try report(cupertino).fixes.count == 26)
    }

    // MARK: Missing
}
