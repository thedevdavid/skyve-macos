import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("DLC list")
struct DlcTests {
    static let appInfo = "Steam/appcache/appinfo.vdf"
    static let holidayGetaways: UInt32 = 4771370

    func dlcs(in roots: Roots = FixtureLayout.roots(in: FixtureLayout.committedFolder)) async -> DLCList {
        await Core.open(roots: roots, processProbe: FakeProcessProbe()).dlcs()
    }

    @Test("prefers the name in Steam's own app cache")
    func steamNames() async throws {
        let copy = try TemporaryFixtures()
        try FileManager.default.createDirectory(at: copy.url(Self.appInfo).deletingLastPathComponent(), withIntermediateDirectories: true)
        try AppInfoFile.data(names: [Self.holidayGetaways: "Cities: Skylines - Holiday Getaways (Steam)", 255710: "Cities: Skylines"])
            .write(to: copy.url(Self.appInfo))

        let list = await dlcs(in: copy.roots)

        #expect(list.dlc(Self.holidayGetaways)?.name == "Cities: Skylines - Holiday Getaways (Steam)")
        #expect(list.dlc(4771380)?.name == "Cities: Skylines - Content Creator Pack: Mansions & Manors")
    }

    @Test("still names the other DLCs when one app's entry in Steam's app cache can't be read")
    func damagedAppInfoEntry() async throws {
        let copy = try TemporaryFixtures()
        var data = AppInfoFile.data(names: [4771380: "Mansions (Steam)", Self.holidayGetaways: "Holiday (Steam)"])
        // The first entry is 4771370; its first key-value type byte comes after the 16-byte
        // file header, the 8-byte entry header and the 60 bytes of entry fields.
        data[16 + 8 + 60] = 0x7F
        try FileManager.default.createDirectory(at: copy.url(Self.appInfo).deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: copy.url(Self.appInfo))

        let list = await dlcs(in: copy.roots)

        #expect(list.dlc(4771380)?.name == "Mansions (Steam)")
        #expect(list.dlc(Self.holidayGetaways)?.name == "Cities: Skylines - Content Creator Pack: Holiday Getaways")
    }
}

/// Including and excluding DLCs in `DlcConfig.xml`, on private copies of the fixtures.
@Suite("DLC exclusion")
struct DlcExclusionTests {
    static let config = "GameData/Skyve/DlcConfig.xml"
    static let playset = "GameData/Skyve/Profiles/Yo.json"
    static let ids: [UInt32] = [4771380, 4771370]

    func modified(_ file: URL) throws -> Date? {
        try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    @Test("excluding writes the removed list and the Current playset, again changes nothing, and including restores the bytes")
    func excludesAndIncludes() async throws {
        let copy = try TemporaryFixtures()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let originalConfig = try Data(contentsOf: copy.url(Self.config))
        let originalPlayset = try Data(contentsOf: copy.url(Self.playset))

        #expect(try await core.setDLCsExcluded(Self.ids, true) != .unchanged)

        // Only the removed list changes, in the order asked, and the game's LF line endings stay.
        let expected = String(decoding: originalConfig, as: UTF8.self).replacing(
            "<RemovedDLCs />",
            with: "<RemovedDLCs>\n    <unsignedInt>4771380</unsignedInt>\n    <unsignedInt>4771370</unsignedInt>\n  </RemovedDLCs>"
        )
        #expect(try copy.read(Self.config) == expected)
        let list = await core.dlcs()
        #expect(Self.ids.allSatisfy { list.dlc($0)?.isExcluded == true && list.dlc($0)?.excludingPlaysets == ["Yo"] })
        #expect(await core.playsets().playsets.first { $0.name == "Yo" }?.excludedDLCs == Self.ids)
        #expect(await core.applyPreview(ofPlaysetNamed: "Yo")?.file(.gameSide(.dlcConfig))?.write == .unchanged)

        let configDate = try modified(copy.url(Self.config))
        let playsetDate = try modified(copy.url(Self.playset))
        #expect(try await core.setDLCsExcluded(Self.ids, true) == .unchanged)
        #expect(try modified(copy.url(Self.config)) == configDate)
        #expect(try modified(copy.url(Self.playset)) == playsetDate)

        try await core.setDLCsExcluded(Self.ids, false)
        #expect(try Data(contentsOf: copy.url(Self.config)) == originalConfig)
        #expect(try Data(contentsOf: copy.url(Self.playset)) == originalPlayset)
    }

    @Test("refuses and writes nothing", arguments: [
        (WritePolicy.refusing, false, false, WriteFailure.refused(.readOnlyModeOn)),
        (.allowing, false, true, .refused(.skyveRunning)),
        (.allowing, true, false, .gameRunning),
    ])
    func refuses(policy: WritePolicy, gameRunning: Bool, skyveRunning: Bool, failure: WriteFailure) async throws {
        let copy = try TemporaryFixtures()
        let probe = FakeProcessProbe(gameRunning: gameRunning, skyveRunning: skyveRunning)
        let core = Core.open(roots: copy.roots, processProbe: probe, writePolicy: policy)
        let config = try Data(contentsOf: copy.url(Self.config))
        let playset = try Data(contentsOf: copy.url(Self.playset))

        await #expect(throws: failure) { try await core.setDLCsExcluded(Self.ids, true) }

        #expect(try Data(contentsOf: copy.url(Self.config)) == config)
        #expect(try Data(contentsOf: copy.url(Self.playset)) == playset)
    }

    /// The golden: Wine Skyve's `DlcConfig.xml` after the player excluded a DLC in its DLC list.
    /// Skyve writes only that file and leaves the Current playset to its next automatic save,
    /// so only `DlcConfig.xml` is compared; the DLCs to exclude are the ones Skyve added.
    @Test(
        "excluding a DLC writes the same DlcConfig.xml as Wine Skyve",
        .disabled("Differs from Skyve: Skyve rewrote the game's LF file with CRLF, and the app keeps its line endings (docs/DECISIONS.md, DLCs); the bytes are otherwise the same")
    )
    func matchesWineSkyveExclusionBytes() async throws {
        let before = GoldenRun.files(of: "dlc-exclude/before", run: GoldenRun.operationsRun)
        let skyve = GoldenRun.files(of: "dlc-exclude/after", run: GoldenRun.operationsRun)
        let config = "Skyve/DlcConfig.xml"
        // Skyve re-saved userGameState.cgs in the same moment, as its own settings writer does.
        #expect(skyve.keys.filter { skyve[$0] != before[$0] && !$0.hasPrefix("Skyve/Profiles/") }.sorted() == [config, "userGameState.cgs"])
        let earlier = Self.removedDLCs(in: before[config])
        let excluded = Self.removedDLCs(in: skyve[config]).filter { !earlier.contains($0) }
        #expect(!excluded.isEmpty)

        let run = try GoldenRun(before: "dlc-exclude/before", run: GoldenRun.operationsRun)
        _ = try await run.core().setDLCsExcluded(excluded, true)

        #expect(run.files()[config] == skyve[config])
    }

    /// The ids in a `DlcConfig.xml`'s removed list, in file order.
    static func removedDLCs(in file: Data?) -> [UInt32] {
        let text = file.map { String(decoding: $0, as: UTF8.self) } ?? ""
        guard let list = text.firstMatch(of: /(?s)<RemovedDLCs>(.*?)<\/RemovedDLCs>/)?.output.1 else { return [] }
        return list.matches(of: /<unsignedInt>(\d+)<\/unsignedInt>/).compactMap { UInt32($0.output.1) }
    }
}

/// Answers the store's `appdetails` with a body per app id, and `success: false` for others.
/// Never reaches the network.
private struct StoreAPI: SteamHTTPClient {
    var bodies: [UInt32: String]

    func post(_ url: URL, form: [URLQueryItem]) async throws -> Data {
        Issue.record("unexpected Web API post to \(url)")
        throw SteamWebAPIError.badStatus(404)
    }

    func get(_ url: URL, query: [URLQueryItem]) async throws -> Data {
        #expect(url.absoluteString == "https://store.steampowered.com/api/appdetails")
        #expect(query.first { $0.name == "l" }?.value == "english")
        let id = try #require(query.first { $0.name == "appids" }?.value.flatMap { UInt32($0) })
        return Data((bodies[id] ?? #"{"\#(id)":{"success":false}}"#).utf8)
    }
}

/// The Steam store's page of each DLC, fetched through a fake client into a temporary app
/// storage folder.
@Suite("DLC store data")
struct DlcStoreTests {
    static let id: UInt32 = 4771370

    func core(in copy: TemporaryFixtures) -> Core {
        var roots = copy.roots
        roots.appStorage = copy.folder.appending(path: "AppStorage", directoryHint: .isDirectory)
        return Core.open(roots: roots, processProbe: FakeProcessProbe())
    }

    static func page(_ data: String) -> String {
        #"{"\#(id)":{"success":true,"data":\#(data)}}"#
    }

    static func details(
        name: String? = nil, summary: String? = nil, isFree: Bool = false, price: String? = nil,
        priceBeforeDiscount: String? = nil, releaseDate: Date? = nil, expectedRelease: String? = nil
    ) -> DLCStoreDetails {
        DLCStoreDetails(
            id: id, name: name, summary: summary, isFree: isFree, price: price,
            priceBeforeDiscount: priceBeforeDiscount, releaseDate: releaseDate, expectedRelease: expectedRelease
        )
    }

    @Test("reads the store's page, and tolerates missing fields and fields of the wrong type", arguments: [
        (
            page(#"{"name":"Holiday","short_description":"<strong>Sun</strong> &amp; &quot;sea&quot;<br>&#169; 2024","is_free":false,"price_overview":{"discount_percent":0,"initial_formatted":"","final_formatted":"$4.99"},"release_date":{"coming_soon":false,"date":"10 Mar, 2015"}}"#),
            details(name: "Holiday", summary: "Sun & \"sea\"\n© 2024", price: "$4.99", releaseDate: Date(timeIntervalSince1970: 1_425_945_600))
        ),
        (
            page(#"{"price_overview":{"discount_percent":40,"initial_formatted":"$9.99","final_formatted":"$5.99"},"release_date":{"coming_soon":true,"date":""}}"#),
            details(price: "$5.99", priceBeforeDiscount: "$9.99", expectedRelease: "TBD")
        ),
        (page(#"{"is_free":true,"release_date":{"coming_soon":true,"date":"Q3 2026"}}"#), details(isFree: true, expectedRelease: "Q3 2026")),
        (page(#"{"name":3,"short_description":[],"is_free":"no","price_overview":"$1","release_date":{"date":"someday"}}"#), details()),
        (page("{}"), details()),
        (#"{"\#(id)":{"success":false}}"#, nil),
        (#"{"\#(id)":{"success":true,"data":[]}}"#, nil),
        (#"{"\#(id)":"nonsense","other":1}"#, nil),
    ] as [(String, DLCStoreDetails?)])
    func readsStorePage(body: String, expected: DLCStoreDetails?) async throws {
        let copy = try TemporaryFixtures()

        let list = try await core(in: copy).refreshDLCStoreDetails([Self.id], using: StoreAPI(bodies: [Self.id: body]))

        #expect(list.dlc(Self.id)?.store == expected)
        #expect(list.storeFetchedAt != nil)
    }

    @Test("a damaged answer throws and keeps what was saved; the game's page adds the DLCs it lists")
    func damagedAnswerKeepsSavedData() async throws {
        let copy = try TemporaryFixtures()
        let core = core(in: copy)
        let saved = try await core.refreshDLCStoreDetails(using: StoreAPI(bodies: [
            255710: #"{"255710":{"success":true,"data":{"name":"Cities: Skylines","dlc":[4999990,"x",-1]}}}"#,
            Self.id: Self.page(#"{"name":"Holiday","price_overview":{"final_formatted":"$4.99"}}"#),
            4999990: #"{"4999990":{"success":true,"data":{"name":"Cities: Skylines - Not Out Yet"}}}"#,
        ]))
        #expect(saved.dlc(4999990)?.displayName == "Not Out Yet")
        #expect(saved.dlc(Self.id)?.store?.price == "$4.99")

        for body in [#"{"4771370":{"success":tr"#, "<html>Too many requests</html>", "[]"] {
            await #expect(throws: SteamWebAPIError.unreadableResponse) {
                try await core.refreshDLCStoreDetails([Self.id], using: StoreAPI(bodies: [Self.id: body]))
            }
        }
        #expect(await core.dlcs() == saved)
    }
}
