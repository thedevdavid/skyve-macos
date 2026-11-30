import FixtureSupport
import Foundation
import Testing

@Suite("Leak scanner")
struct LeakScannerTests {
    /// One input the scanner reads, under a label that names it in a failure.
    struct Sample: Sendable, CustomTestStringConvertible {
        var label: String
        var bytes: Data
        var file = "a.txt"
        var knownSteamAccounts: Set<String> = []
        var username = "jane"

        var testDescription: String { label }

        init(_ label: String, _ text: String, file: String = "a.txt", knownSteamAccounts: Set<String> = [], username: String = "jane") {
            self.label = label
            bytes = Data(text.utf8)
            self.file = file
            self.knownSteamAccounts = knownSteamAccounts
            self.username = username
        }

        /// `text` after a few bytes that aren't UTF-8, as in a `.cgs` or a DLL.
        static func binary(_ label: String, header: [UInt8], _ text: String, file: String, knownSteamAccounts: Set<String> = []) -> Sample {
            var sample = Sample(label, "", file: file, knownSteamAccounts: knownSteamAccounts)
            sample.bytes = Data(header) + Data(text.utf8)
            return sample
        }

        /// `text` as one entry of a .NET assembly's user strings heap (its length, UTF-16LE, a
        /// terminal byte), between two other entries, after a header of odd length.
        static func userString(_ label: String, _ text: String) -> Sample {
            var heap: [UInt8] = [0x00]
            for string in ["Loading", text, "Done"] {
                heap += [UInt8(string.utf16.count * 2 + 1)] + string.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } + [0x00]
            }
            var sample = Sample(label, "", file: "Mod.dll")
            sample.bytes = Data([0x4D, 0x5A, 0x90]) + Data(heap)
            return sample
        }

        /// `text` as Latin-1 after a few bytes that aren't UTF-8.
        static func latin1(_ label: String, header: [UInt8], _ text: String, file: String, username: String) -> Sample {
            var sample = Sample(label, "", file: file, username: username)
            sample.bytes = Data(header) + (text.data(using: .isoLatin1) ?? Data())
            return sample
        }

        func leaks() -> [Leak.Kind] {
            let retired = RetiredItems(digests: [RetiredItems.digest(ofName: "Retired Mod_v2")])
            return LeakScanner(currentUsername: username, knownSteamAccounts: knownSteamAccounts, retiredItems: retired).leaks(in: bytes, file: file).map(\.kind)
        }
    }

    @Test("flags each kind of personal data, in text and inside binary files", arguments: [
        (Sample("other home path", "/Users/someone/Library"), Leak.Kind.homePath),
        (Sample("Wine home path", #"Z:\Users\someone\AppData"#), .homePath),
        (Sample("escaped Windows home path", #"C:\\users\\someone\\AppData"#), .homePath),
        (Sample("home path one letter off the fixture's", "/Users/fixtures/x"), .homePath),
        (.binary("home path in a .cgs", header: [0x43, 0x47, 0x53, 0x46, 0x03, 0x00, 0xFF, 0xFE], "/Users/someone/x", file: "userGameState.cgs"), .homePath),
        (Sample("username as a word, any case", "by Jane today"), .username),
        (Sample("Steam id", #""SteamID" "76561198012345678""#, file: "a.vdf"), .steamId),
        (Sample("subscribing account", #""subscribedby"\#t\#t"79300001""#, file: "a.acf"), .steamAccount),
        (Sample("account in a userdata path", "/Library/Application Support/Steam/userdata/79300001/config/localconfig.vdf"), .steamAccount),
        (Sample("account in a Windows userdata path", #"Steam\userdata\79300001\241100"#), .steamAccount),
        (Sample("account as a Steam3 id", "[U:1:79300001]"), .steamAccount),
        (.userString("home path in a DLL's user strings", "/Users/someone/x"), .homePath),
        (.userString("username in a DLL's user strings", "Jane"), .username),
        (.userString("retired item in a DLL's user strings", "Retired Mod_v2"), .retiredItem),
        (.latin1("username in Latin-1", header: [0x43, 0x47, 0x53, 0x46, 0xFF], "by Jos\u{E9} today", file: "userGameState.cgs", username: "jos\u{E9}"), .username),
        (.binary("known account in a DLL", header: [0x4D, 0x5A, 0xFF, 0x00], "author 79300001;", file: "Mod.dll", knownSteamAccounts: ["79300001"]), .steamAccount),
        (.binary("pdx_acc_sid in a .cgs", header: [0x43, 0x47, 0x53, 0x46, 0x04, 0x00, 0xFF, 0x0B], "pdx_acc_sid", file: "userGameState.cgs"), .paradoxAccount),
        (.binary("pdx_acc_linked in a .cgs", header: [0x43, 0x47, 0x53, 0x46, 0x04, 0x00, 0xFF, 0x0B], "pdx_acc_linked", file: "userGameState.cgs"), .paradoxAccount),
        (.binary("pdxLoginUsed in a .cgs", header: [0x43, 0x47, 0x53, 0x46, 0x04, 0x00, 0xFF, 0x0B], "pdxLoginUsed", file: "userGameState.cgs"), .paradoxAccount),
        (Sample("retired item, in any case and spacing", #"{"Name": "the RETIRED mod-V2 pack"}"#), .retiredItem),
    ])
    func flagsEachKindOfLeak(sample: Sample, kind: Leak.Kind) {
        #expect(sample.leaks() == [kind])
    }

    @Test("accepts the fixture's own names and placeholders, and look-alikes that aren't personal", arguments: [
        Sample("fixture home path", "/Users/fixture/Library/Application Support/Steam"),
        Sample("fixture Wine home path", #"Z:\Users\fixture\AppData"#),
        Sample("fixture home path in XML", "<Path>/Users/fixture</Path>"),
        Sample("username inside a longer word", "janeway"),
        Sample("the fixture username on the fixture machine", "/Users/fixture", username: "fixture"),
        Sample(
            "placeholder Steam ids",
            [FixtureLayout.steamID, FixtureLayout.authorSteamID(1), FixtureLayout.authorSteamID(42)].joined(separator: ","),
            file: "a.json"
        ),
        Sample("placeholder subscribing account", #""subscribedby"\#t\#t"\#(FixtureLayout.steamAccount)""#, file: "a.acf"),
        Sample("placeholder account in every form", "userdata/\(FixtureLayout.steamAccount)/x [U:1:\(FixtureLayout.steamAccount)]"),
        Sample("known account inside longer numbers", "1793000012 and 279300001", file: "a.acf", knownSteamAccounts: ["79300001"]),
        Sample("17 digits inside a longer number", "1234765611980123456789", file: "a.acf"),
        Sample("a Paradox content pack", "BuildingUnlocked[PDX04_Udon Shop]", file: "userGameState.cgs"),
    ])
    func acceptsNonLeaks(sample: Sample) {
        #expect(sample.leaks() == [])
    }
}
