import FixtureSupport
import Foundation
import Testing

/// Trimming deletes whole entries and keeps every other byte as the game, Steam or Skyve
/// wrote it.
@Suite("Entry trim")
struct EntryTrimTests {
    let items = ItemSet(workshopIDs: ["111", "222"])
    let workshop = "/Users/jane/Library/Application Support/Steam/steamapps/workshop/content/255710"

    @Test("keeps phantom exclusions and doesn't match an id inside a longer one")
    func matchesWholeWorkshopIDs() {
        let lines = [
            "<AssetConfig>\r\n  <ExcludedAssets>\r\n",
            "    <string>\(workshop.lowercased())/111/a.crp</string>\r\n",
            "    <string>\(workshop.lowercased())//111/a.crp</string>\r\n",
            "    <string>\(workshop.lowercased())/1111/a.crp</string>\r\n",
            "    <string>\(workshop.lowercased())/9111/a.crp</string>\r\n",
            "  </ExcludedAssets>\r\n</AssetConfig>",
        ]

        let trimmed = TrimmedFile.assetConfig.trim(bytes(lines.joined()), to: items)

        #expect(trimmed == bytes(lines[0] + lines[1] + lines[2] + lines[5]))
    }

    @Test("keeps a playset's line endings, and drops the comma before a removed last entry")
    func trimsPlayset() {
        let playset = """
            {\r
              "Name": "Main",\r
              "Assets": [\r
                {\r
                  "RelativePath": "%WORKSHOP%/222/a.crp",\r
                  "SteamId": 222\r
                },
                {\r
                  "RelativePath": "%WORKSHOP%/333/b.crp",\r
                  "SteamId": 333\r
                }\r
              ],\r
              "Mods": [\r
                {\r
                  "Enabled": true,\r
                  "RelativePath": "%CITIES%/Cities.app/Contents/Resources/Files/Mods/HardMode",\r
                  "SteamId": 0\r
                },\r
                {\r
                  "Enabled": true,\r
                  "RelativePath": "%WORKSHOP%//111",\r
                  "SteamId": 111\r
                }\r
              ]\r
            }
            """

        let trimmed = TrimmedFile.playset.trim(bytes(playset), to: items)

        let expected = """
            {\r
              "Name": "Main",\r
              "Assets": [\r
                {\r
                  "RelativePath": "%WORKSHOP%/222/a.crp",\r
                  "SteamId": 222\r
                }
              ],\r
              "Mods": [\r
                {\r
                  "Enabled": true,\r
                  "RelativePath": "%CITIES%/Cities.app/Contents/Resources/Files/Mods/HardMode",\r
                  "SteamId": 0\r
                },\r
                {\r
                  "Enabled": true,\r
                  "RelativePath": "%WORKSHOP%//111",\r
                  "SteamId": 111\r
                }\r
              ]\r
            }
            """
        #expect(trimmed == bytes(expected))
    }

    @Test("leaves the committed fixtures unchanged when trimmed to their own item set")
    func committedFixturesAreTrimmed() throws {
        let items = ItemSet(
            workshopIDs: ["2040656402", "2041457644", "2881031511", "2102000000", "3520000000", "2060000000", "841000000", "1330000000", "2810000000"],
            keptEntries: [
                KeptEntry(file: .assetConfig, text: "/3810000000/"),
                KeptEntry(file: .playset, text: "Sample Asset 030 Φ.crp"),
            ] + ["2840000000", "2360000000", "3110000000", "2820000000", "2650000000"].map {
                KeptEntry(file: .compatibilityCatalogue, text: "\"SteamId\": \($0),")
            }
        )
        let wineSkyve = "CrossOver/Bottles/Skyve/drive_c/users/crossover/AppData/Local/Skyve-CS1"
        let files: [(TrimmedFile, String)] = [
            (.workshopRecord, "Steam/steamapps/workshop/appworkshop_255710.acf"),
            (.assetInfoCache, "GameData/Skyve/AssetInfoCache.xml"),
            (.modConfig, "GameData/Skyve/ModConfig.xml"),
            (.assetConfig, "GameData/Skyve/AssetConfig.xml"),
            (.subscriptionList, "GameData/Skyve/SubscriptionList.txt"),
            (.playset, "GameData/Skyve/Profiles/Yo.json"),
            (.playset, "GameData/Skyve/Profiles/Yo-test.json"),
            (.compatibilityCatalogue, "\(wineSkyve)/CompatibilityDataCache.json"),
            (.steamModsCache, "\(wineSkyve)/SteamModsCache.json"),
        ]
        for (file, path) in files {
            let committed = try Data(contentsOf: FixtureLayout.committedFolder.appending(path: path))
            #expect(file.trim(committed, to: items) == committed, "\(path)")
            #expect(file.trim(committed, to: ItemSet(workshopIDs: [])).count < committed.count, "no entries found in \(path)")
        }
    }

    // MARK: Helpers

    private func bytes(_ text: String) -> Data {
        Data(text.utf8)
    }
}
