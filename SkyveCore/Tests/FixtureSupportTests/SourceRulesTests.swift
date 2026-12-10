import FixtureSupport
import Foundation
import Testing

/// Rules about the repository's own sources that a build can't catch.
@Suite("Source rules")
struct SourceRulesTests {
    static let repo = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The app's write policy comes only from its **Read-only mode** setting: only
    /// `App/ReadOnlyModeSetting.swift` names a policy, the one `Core.open` passes its launch
    /// policy, and the one `setWritePolicy` passes what the setting gives. No core source passes
    /// the allowing policy; the one exception is the live apply test's Debug-only `live-apply`
    /// command, outside the core.
    @Test("the app's write policy comes only from its Read-only mode setting")
    func appPolicyFromSetting() throws {
        let app = try Self.swiftSources(in: Self.repo.appending(path: "App"))
        try #require(!app.isEmpty)
        #expect(app.filter { $0.text.contains(".allowing") || $0.text.contains(".refusing") }.map(\.name) == ["ReadOnlyModeSetting.swift"])
        let opens = app.flatMap { source in source.text.matches(of: /Core\.open\([^)]*\)/).map { String($0.output) } }
        #expect(opens.count == 1)
        #expect(opens.allSatisfy { $0.hasSuffix("writePolicy: ReadOnlyModeSetting.launchPolicy)") })
        let switches = app.flatMap { source in source.text.matches(of: /setWritePolicy\((.*)\)/).map { String($0.output.1) } }
        #expect(switches.count == 1)
        #expect(switches.allSatisfy { $0.hasPrefix("ReadOnlyModeSetting.policy(") })
        let core = try Self.swiftSources(in: Self.repo.appending(path: "SkyveCore/Sources"))
        let liveApply = "live-apply/main.swift"
        #expect(core.filter { $0.name != "WritePolicy.swift" && $0.path != liveApply && $0.text.contains(".allowing") }.map(\.name) == [])
        let tool = try #require(core.first { $0.path == liveApply }?.text)
        let debugOnly = try #require(tool.firstMatch(of: /\n#if DEBUG\n([\s\S]*)\n#else\n[\s\S]*\n#endif\n$/)?.output.1)
        #expect(tool.ranges(of: ".allowing").count == debugOnly.ranges(of: ".allowing").count)
    }

    /// The app can't link FixtureSupport, so `App/FixtureSetup.swift` repeats the fixture
    /// layout. A layout change that it misses would open the screenshot run on the
    /// wrong folders without breaking the build.
    @Test("the app's fixture runs open every fixture root")
    func appFixtureRootsInStep() throws {
        let setup = try String(contentsOf: Self.repo.appending(path: "App/FixtureSetup.swift"), encoding: .utf8)
        let missing = FixtureLayout.rootPaths.filter { !setup.contains(#"fixtures.appending(path: "\#($0)""#) }
        #expect(missing == [], "App/FixtureSetup.swift doesn't open these fixture roots: \(missing)")
    }

    /// Only `Writing/` removes or trashes anything, so every removal passes the write gate's
    /// policy and process checks, and no test can reach the user's Trash through a side door.
    @Test("only the write gate removes files or moves them to the Trash")
    func removalsOnlyInWriting() throws {
        let core = try Self.swiftSources(in: Self.repo.appending(path: "SkyveCore/Sources/SkyveCore"))
        try #require(!core.isEmpty)
        let outside = core.filter { !$0.path.hasPrefix("Writing/") && ($0.text.contains("trashItem(") || $0.text.contains(".removeItem(")) }
        #expect(outside.map(\.path) == [], "these files remove or trash files outside Writing/")
    }

    /// `docs/DECISIONS.md`: the core has no third-party dependencies.
    @Test("the core package has no package dependencies")
    func noPackageDependencies() throws {
        let manifest = try String(contentsOf: Self.repo.appending(path: "SkyveCore/Package.swift"), encoding: .utf8)
        #expect(!manifest.contains(".package("))
        // A target's `dependencies:` is indented further; the package's own is an argument of `Package(`.
        #expect(manifest.firstMatch(of: /(?m)^    dependencies:/) == nil)
    }

    /// `docs/RELEASING.md`: every version ships with its notes, which What's New shows.
    @Test("the release notes have an entry for the app's version")
    func releaseNotesCoverTheVersion() throws {
        let config = try String(contentsOf: Self.repo.appending(path: "Config/App.xcconfig"), encoding: .utf8)
        let version = try #require(config.firstMatch(of: /(?m)^MARKETING_VERSION = (\S+)/)?.output.1)
        let data = try Data(contentsOf: Self.repo.appending(path: "App/ReleaseNotes.json"))
        let entries = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let entry = try #require(entries.first { $0["version"] as? String == String(version) }, "add notes for \(version) to App/ReleaseNotes.json")
        #expect((entry["notes"] as? [String])?.isEmpty == false)
    }

    /// Numeric literals the app may give `.padding(`, `spacing:`, `.frame(` or
    /// `Spacer(minLength:`, each as `<file>:<the literal's text>` with the reason. A window's or
    /// sheet's size and a table's floor are sizes, not spacing, and have no system default.
    static let allowedSpacingLiterals: [String: String] = [
        "SkyveMacApp.swift:.frame(minWidth: 1000, minHeight: 640)": "the main window's minimum size",
        "SettingsView.swift:.frame(width: 560)": "the Settings window's width, which a TabView of forms doesn't give itself",
        "WhatsNew.swift:.frame(minWidth: 480, minHeight: 360)": "the What's New window's minimum size",
        "LogTraceSheet.swift:.frame(minWidth: 720, idealWidth: 900, minHeight: 480, idealHeight: 640)": "the sheet's size",
        "FirstRunSheet.swift:.frame(minWidth: 520, idealWidth: 560, minHeight: 480, idealHeight: 600)": "the sheet's size",
        "UtilitiesWorkshopLists.swift:.frame(minWidth: 620, idealWidth: 700, minHeight: 560, idealHeight: 640)": "the sheet's size",
        "UtilitiesWorkshopLists.swift:.frame(minHeight: 200)": "the list's table keeps rows visible above the form in the sheet",
        "PlaysetsView.swift:.frame(minWidth: 220, idealWidth: 260, maxWidth: 360)": "the playset list pane's limits in the split view",
        "PlaysetsView.swift:.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)": "the playset detail pane's minimum width in the split view",
        "PlaysetDetail.swift:.frame(minHeight: 120)": "keeps both contents tables visible in the vertical split",
        "LibraryFilters.swift:.frame(width: 340)": "the filter popover's form, which has no natural width",
    ]

    /// A spacing or size modifier with a number in it. `spacing: 0`, which joins views without
    /// a gap, isn't a metric and isn't matched.
    static var spacingLiteral: Regex<Substring> {
        #/\.padding\([^)]*\d[^)]*\)|\b(?:spacing|Spacing):\s*(?:0\.\d*[1-9]|[1-9][\d.]*)|\.frame\([^)]*\d[^)]*\)|Spacer\(minLength:\s*\d[^)]*\)/#
    }

    /// The app takes its padding, margins and stack spacing from the system: default `padding()`,
    /// `Form`, `Table` and `GroupBox` insets, `.scenePadding()` and `.contentMargins`.
    @Test("the app's spacing comes from the system, not numeric literals")
    func noSpacingLiterals() throws {
        let app = try Self.swiftSources(in: Self.repo.appending(path: "App"))
        try #require(!app.isEmpty)
        let found = app.flatMap { source in
            source.text.matches(of: Self.spacingLiteral).map { "\(source.name):\($0.output.replacing(/\s+/, with: " "))" }
        }
        #expect(Set(found).subtracting(Self.allowedSpacingLiterals.keys).sorted() == [], "use the system's spacing, or allow a size in SourceRulesTests with a reason")
        #expect(Set(Self.allowedSpacingLiterals.keys).subtracting(found).sorted() == [], "these allowed literals are gone; remove them")
    }

    /// AGENTS.md: one test file per area. An area tested under another name is listed here.
    static let areaTestFiles: [String: [String]] = [
        "GameState": ["GameSideFilesTests"],
        // The gate's writes, refusals and read-only reasons are tested through what uses them.
        "Writing": ["ApplyPreviewTests", "CoexistenceTests"],
    ]

    @Test("every core area has a test file")
    func everyAreaTested() throws {
        let sources = Self.repo.appending(path: "SkyveCore/Sources/SkyveCore")
        let tests = Self.repo.appending(path: "SkyveCore/Tests/SkyveCoreTests")
        let areas = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
        try #require(!areas.isEmpty)
        let testFiles = Set(try FileManager.default.contentsOfDirectory(atPath: tests.path(percentEncoded: false)))
        let untested = areas.filter { area in
            !(Self.areaTestFiles[area] ?? ["\(area)Tests"]).contains { testFiles.contains("\($0).swift") }
        }
        #expect(untested.sorted() == [], "add a <Area>Tests.swift, or list the area in areaTestFiles")
    }

    /// AGENTS.md: no test for UI text. A core test asserts the case or kind it gets, not the
    /// sentence the app shows for it. These comparisons are of text read from another tool's
    /// file, each as `<test file>:<what is compared>` with the reason.
    static let allowedTextComparisons: [String: String] = [
        "WorkshopTests:transferMod.title": "a Workshop item's title from Steam's recorded response",
        "WorkshopTests:mapMod.title": "a Workshop item's title from the test's Steam response",
        "LogsTests:deflated.traces.first?.title": "a trace's title is the game log's own line",
        "CupertinoTests:fix01?.title": "a fix's title from the fixture's own Fix catalog",
    ]

    /// A message, sentence or title compared to a string literal, in either order, or a message
    /// searched for one.
    static var textComparison: Regex<(Substring, Substring?, Substring?, Substring?)> {
        #/([\w.?!\[\]]+\.(?:message|sentence|title))\s*==\s*"|"\s*==\s*([\w.?!\[\]]+\.(?:message|sentence|title))\b|([\w.?!\[\]]+\.message)\??\.contains\(\s*"/#
    }

    @Test("core tests don't compare UI text to a string")
    func noUITextComparisons() throws {
        let tests = try Self.swiftSources(in: Self.repo.appending(path: "SkyveCore/Tests/SkyveCoreTests"))
        try #require(!tests.isEmpty)
        let found = tests.flatMap { source in
            source.text.split(separator: "\n").flatMap { line in
                line.matches(of: Self.textComparison).compactMap { match in
                    (match.output.1 ?? match.output.2 ?? match.output.3).map { "\(source.name.replacing(".swift", with: "")):\($0)" }
                }
            }
        }
        #expect(Set(found).subtracting(Self.allowedTextComparisons.keys).sorted() == [], "assert the case or kind instead, or allow a reader's value in SourceRulesTests with a reason")
        #expect(Set(Self.allowedTextComparisons.keys).subtracting(found).sorted() == [], "these allowed comparisons are gone; remove them")
    }

    /// Single words `CONTEXT.md` avoids that a real API or the glossary itself needs, each
    /// with the reason.
    static let allowedAvoidWords: [String: String] = [
        "active": "SwiftUI and AppKit state names, such as `isActive`",
        "activate": "AppKit's `NSWorkspace.activateFileViewerSelecting`",
        "cache": "the files Skyve and the Companion mod name caches, such as `AssetInfoCache.xml`",
        "catalogue": "Skyve's catalogue file, read by `CompatibilityCatalogue`",
        "checked": "`withCheckedContinuation` and Steam's check dates",
        "collection": "Swift's `Collection`",
        "content": "SwiftUI's `LabeledContent`, `ToolbarContent` and the playset's contents",
        "diff": "the word in other identifiers' plain sense",
        "dll": "a mod's main DLL, which the **Mod** owns",
        "duplicate": "duplicate assets in a cleanup, and duplicating a playset",
        "installed": "the installed state of packages, DLCs and the Steam app",
        "item": "SwiftUI's `ToolbarItem`, Foundation's `URLQueryItem`, report and trash items",
        "load": "the **Load order**",
        "lock": "`Mutex.withLock`",
        "select": "Skyve's `selectOne` action",
        "switch": "Swift's `switch` and Skyve's `switchTo` action",
    ]

    /// Identifiers that name something outside this app by its own name: Skyve's compatibility
    /// enums (`dependencyMod`, `selectOne`, `alternative`, `requirementAlternative`), Steam's and
    /// Cupertino's fields (`needsUpdate`, `isSafeMode`), Skyve's `%LOCALAPPDATA%` token,
    /// `SubscriptionTransfer.xml`, the report categories Skyve shows (`missingDependency`,
    /// `alternatives`), and in the log redaction a regex's alternatives and replacement and the
    /// Steam account ids it takes out.
    static let allowedAvoidIdentifiers: Set<String> = [
        "dependencyMod", "selectOne", "alternative", "requirementAlternative", "needsUpdate", "isSafeMode",
        "localAppData", "SubscriptionTransferFile", "transferFileName", "missingDependency", "alternatives",
        "replacement", "placeholderSteamID", "steamIDBase",
        // SwiftUI's own modifier.
        "layoutPriority",
    ]

    @Test("identifiers don't use the words CONTEXT.md avoids")
    func noAvoidedWordsInIdentifiers() throws {
        let terms = try Self.avoidedTerms()
        try #require(terms.count > 20)
        var found: [String: Set<String>] = [:]
        for folder in ["SkyveCore/Sources/SkyveCore", "App"] {
            for source in try Self.swiftSources(in: Self.repo.appending(path: folder)) {
                for identifier in Self.identifiers(in: source.text) where !Self.allowedAvoidIdentifiers.contains(identifier) {
                    let words = Self.words(of: identifier)
                    for term in terms where Self.contains(words, term) {
                        found[term.joined(separator: " "), default: []].insert(identifier)
                    }
                }
            }
        }
        #expect(found.mapValues { $0.sorted() } == [:], "rename these, or allow them in SourceRulesTests with a reason")
    }

    /// Each `_Avoid_:` term in `CONTEXT.md` as lowercased words, without the allowed single words.
    static func avoidedTerms() throws -> [[String]] {
        let context = try String(contentsOf: repo.appending(path: "CONTEXT.md"), encoding: .utf8)
        return context.split(separator: "\n").filter { $0.hasPrefix("_Avoid_:") }.flatMap { line in
            line.dropFirst("_Avoid_:".count).replacing(/\([^)]*\)/, with: "").split(separator: ",").map { term in
                term.split(separator: " ").flatMap { words(of: String($0)) }
            }
        }
        .filter { !$0.isEmpty && !($0.count == 1 && allowedAvoidWords[$0[0]] != nil) }
    }

    /// The identifiers in Swift source, leaving out comments and string literals.
    static func identifiers(in source: String) -> Set<String> {
        let code = source
            .replacing(/(?s)\/\*.*?\*\//, with: " ")
            .replacing(/\/\/[^\n]*/, with: " ")
            .replacing(/(?s)""".*?"""/, with: " ")
            .replacing(/#"[^\n]*?"#/, with: " ")
            .replacing(/"(?:\\.|[^"\\\n])*"/, with: " ")
        return Set(code.matches(of: /[A-Za-z_][A-Za-z0-9_]*/).map { String($0.output) })
    }

    /// An identifier's camel-case words, lowercased: `ModDLLName` is `mod`, `dll`, `name`.
    static func words(of identifier: String) -> [String] {
        identifier.matches(of: /[A-Z]+(?![a-z])|[A-Z]?[a-z]+|[0-9]+/).map { $0.output.lowercased() }
    }

    /// Whether `words` holds `term`'s words in a row, the last one maybe in the plural.
    static func contains(_ words: [String], _ term: [String]) -> Bool {
        guard words.count >= term.count else { return false }
        let last = term[term.count - 1]
        let plurals: Set<String> = [last, last + "s", last.hasSuffix("y") ? last.dropLast() + "ies" : last + "es"]
        return (0...(words.count - term.count)).contains { start in
            zip(words[start...].prefix(term.count - 1), term.dropLast()).allSatisfy { $0 == $1 }
                && plurals.contains(words[start + term.count - 1])
        }
    }

    static func swiftSources(in folder: URL) throws -> [(name: String, path: String, text: String)] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        let prefix = folder.standardizedFileURL.path(percentEncoded: false)
        var sources: [(name: String, path: String, text: String)] = []
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let path = String(url.standardizedFileURL.path(percentEncoded: false).dropFirst(prefix.count).drop { $0 == "/" })
            sources.append((url.lastPathComponent, path, try String(contentsOf: url, encoding: .utf8)))
        }
        return sources
    }
}
