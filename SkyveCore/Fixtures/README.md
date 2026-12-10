# Fixtures

Anonymized copies of real files from a Mac, opened by the tests as the core's roots:

| Root | Folder |
|---|---|
| Game install | `Steam/steamapps/common/Cities_Skylines/` |
| Steam | `Steam/` |
| Workshop folder | `Steam/steamapps/workshop/content/255710/` |
| Game data folder | `GameData/` (its Skyve folder is `GameData/Skyve/`) |
| CrossOver bottles (optional) | `CrossOver/Bottles/` |

A state the live data doesn't contain is derived in a `TemporaryFixtures` copy at `Core.open`, never committed.

## Anonymization

The files were captured from the live folders, then every third-party Workshop id and name was mapped to a synthetic one with one private mapping, kept outside the repository: ids keep their digit count, first two digits and order; titles, assets, folders, authors (`Author NN`), DLC creators (`Creator NN`), catalogue notes, links (`https://example.com/links/NN`) and Cupertino's fix and check ids (`sample.fix-NN`, `advisory.sample-NN`) are replaced the same way everywhere, the goldens and the tests included. The **Companion mod** (2881031511), Harmony (2040656402), Patch Loader (2041457644), the game (255710) and its own mods, Cupertino, and the DLC ids and names are kept. The `.enabled` keys in every `userGameState.cgs` were recomputed for the mapped paths, as the capture recomputes them.

The anonymizer that applies this mapping to a new capture lives with the mapping, outside the repository, in `~/Documents/skyve-macos-gate/anon/`.

## Rebuilding

One command captures the whole tree from this Mac's live folders into a new temporary folder:

```bash
tools/capture-fixtures.sh
```

It only reads the live folders. The item set and the entries kept on purpose are private: the script sources `~/Documents/skyve-macos-gate/fixture-set.sh` (or `$SKYVE_FIXTURE_SET`) and stops if it is missing. It runs `capture-fixtures --placeholders` with that set, which copies, trims and sanitises the files and scans the result for leaks.

The output is real data, so it is a starting point, not a byte-for-byte reproduction of this folder: anonymize it with the private mapping and the same `.enabled` recomputation, review it, and only then lay the test assemblies over it with `FixtureAssemblies/build.sh <folder>` (needs Mono's `mcs`) and copy anything here.

**Live drift.** Besides the mapping, a new capture differs in the Workshop record's live timestamps (`TimeLastUpdated`, `TimeLastAppRan` and each item's `timetouched`), which Steam updates as it runs, and in `GameData/Cupertino/report.json`, which Cupertino rewrites at every start. Keep the committed values unless a test needs new ones.

The leak scan flags home paths other than `/Users/fixture`, the current username, Steam user ids, 32-bit Steam account ids (in a `subscribedby` value, a Steam `userdata` folder or a `[U:1:…]` id, and any account id read from the live Steam folder, anywhere), and Paradox account entries. Binary files are scanned too. `CommittedFixturesTests` also fails if any real id or name of the retired, pre-anonymization item set comes back; `RetiredItems.committedFixtures` in `FixtureSupport` holds them only as SHA-256 digests.

Rules:

- Only copies of real files, captured with `tools/capture-fixtures.sh` and reviewed before they are added here. Never hand-written stand-ins for files Skyve or the game write. The one exception is the anonymization: the committed tree is transformed from the captured bytes with the private mapping and the `.enabled` recomputation, never written by this app's writer.
- Every home path is `/Users/fixture`. No real username, no Steam user id and no real third-party Workshop id or name. `CommittedFixturesTests` fails otherwise.
- `userGameState.cgs` is not a plain copy: the capture tool recomputes its `.enabled` keys for the rewritten paths and trims it, so it is produced by this app's settings-file writer. Its byte-exact round trip is proven by the live suite, not by this fixture.
- **Trim:** the Workshop record, `AssetInfoCache.xml`, `ModConfig.xml`, `AssetConfig.xml` and the playsets are trimmed by deleting whole entries, so every kept byte, line endings included, is as written. They keep the entries of the item set; `ModConfig.xml` and the playsets also keep every game mod and local mod. When a playset's last array element is deleted, the comma before it goes too. `DlcConfig.xml` lists no Workshop packages and is copied whole.
- **Kept on purpose:** `AssetConfig.xml` also keeps the exclusions of 3810000000, an item that isn't in the Workshop tree, with their phantom exclusion twins. The playsets also keep one asset of 1120000000, `Sample Asset 030 Φ.crp`, whose name isn't ASCII.
- Golden files for changed-state bytes come only from a Wine Skyve run on throwaway data, anonymized with the same mapping and recomputation. Never generate them with this app's own writer.

## Playsets

- `GameData/Skyve/Profiles/Yo.json` and `Yo-test.json` are the real playsets, trimmed by deleting whole entry blocks so every kept byte is as Skyve wrote it, apart from the mapped ids and names. They keep the shared item set, the built-in (`%CITIES%`) and local (`%LOCALAPPDATA%`) mods, and one asset with a non-ASCII name from an item that isn't in the fixture Workshop folder.
- `Yo.json` also has both `%WORKSHOP%/2810000000` and `%WORKSHOP%//2810000000`, from Skyve's duplicate-path bug.
- `Yo-test.json` was edited outside Skyve on the real Mac: one line ends in a bare LF, and the file ends with a newline. It is kept as found, because it shows a playset that doesn't round-trip.
- `CurrentPlayset` names `Yo`.
- `CrossOver/Bottles/Skyve/…/Skyve-CS1/SessionSettings.json` is a real Wine Skyve settings file from one bottle, renamed to the neutral bottle name `Skyve` by `--bottle`.

## Cupertino report

- `GameData/Cupertino/report.json` is a whole copy of the live **Cupertino report** (schema 1, Cupertino 0.9.7.14), with its fix and check ids anonymized. Cupertino already writes `~` for the home folder. It is from a safe-mode session, so all 26 fixes are `Skipped`; tests derive other states from it in a temporary copy.

## Compatibility

- The same bottle folder holds Wine Skyve's compatibility files, captured with the rest:
  - `CompatibilityDataCache.json`, the catalogue, trimmed to the item set plus the entries the report tests install: Cache Sample (2840000000), incompatible with Trade Sample Manager; the old Harmony (2360000000), broken and succeeded by Harmony; Compound Sample (3110000000), which needs a DLC and items that aren't installed; Trade Sample Controller (2820000000), with the same functionality as Trade Sample Manager; and Sample Networks (2650000000), broken, whose Steam title says so too. `Authors` keeps only the authors of kept packages. The blacklists are whole.
  - `SteamModsCache.json`, Skyve's cache of public Steam data, trimmed to the item set.
  - `SteamDlcsCache.json` and `CompatibilitySnoozed.json`, copied whole. They hold no account data.
- **Author ids:** in the catalogue and the Steam cache, each distinct Steam user id becomes its own placeholder, `76561190000000001`, `…002` and so on, so the catalogue's packages still join to their authors. The leak scan accepts these placeholders.
- The report tests answer Steam requests with `SteamWebAPI/GetPublishedFileDetails.json`. The capture asks for the catalogue entries above and Grid Sample Manager (2105000000), the required item that is neither installed nor in the catalogue, besides the item set.
- Tests that need a requirement or a status the catalogue doesn't hold edit the imported copy in a temporary copy's app storage (`TemporaryFixtures.editImportedSnapshot` in the tests' `Support/ImportedFixtures.swift`), never the bottle's catalogue.

## Load order

- The `<LoadOrder>` values in `GameData/Skyve/ModConfig.xml` are real output of Skyve's own load order. They are the oracle for a load-order change: they show the tie order is game mods, then local mods, then Workshop packages, each by folder name, not library order. The mapping keeps the order of ids and names, so the ties still hold. Check a change against them first.

## Packages and the Workshop record

- **Subscription list:** `GameData/Skyve/SubscriptionList.txt` is the **Companion mod**'s list of subscribed ids, trimmed to the item set line by line.
- **Item set:** the Workshop tree holds the shared batch-2 item set: 841000000, 1330000000, 2040656402, 2041457644, 2060000000, 2102000000, 2810000000, 2881031511 and 3520000000. `appworkshop_255710.acf` and `Skyve/AssetInfoCache.xml` are copies trimmed to those items. Every `subscribedby` is the placeholder account `10000000`.
- **Local mods:** `GameData/Addons/Mods/` holds `AlphaLocalMod`, `LocalLights`, `LocalLightsExtra`, `SampleLocalMod` and `TestLocalMod`, besides Cupertino.
- **Placeholders:** third-party content is never committed. In the Workshop tree, `GameData/Addons/Mods/` and the game's `Files/Mods/`, each file keeps its (mapped) name and path, and holds the 11 bytes `placeholder`. `.DS_Store` files and Skyve's `App/` folder in 2881031511 are left out.
- **Test assemblies:** the main DLL of each mod in the item set (`SampleErrorMod`, `SampleMapMod`, `SampleTransferMod`, the Companion mod, Harmony and Patch Loader) and of `Addons/Mods/LocalLights` (assembly `LocalLights0`) is a tiny assembly built from our own C# in `SkyveCore/FixtureAssemblies/`. `CitiesHarmony.API.dll` in 2881031511 is one too, with no `IUserMod`. So is `Addons/Mods/Cupertino/Cupertino.dll`, which embeds our own synthetic **Fix catalog** (`FixtureAssemblies/Cupertino.fixcatalog.json`, its ids the report's `sample.fix-NN` and `advisory.sample-NN`, its links `https://example.com/links/NN`): it leaves out `sample.fix-26` and `advisory.sample-09`, lists a `sample.fix-90` the report doesn't name, and targets one Workshop id that isn't installed (3530000000). Rebuild them with `SkyveCore/FixtureAssemblies/build.sh` (needs Mono's `mcs`); it builds the same bytes every time.

## Steam Web API

- `SteamWebAPI/GetPublishedFileDetails.json` is a real response from Steam's public, keyless `GetPublishedFileDetails`, recorded by `capture-fixtures --steam-details` for the item set, the compatibility items above and the id `1`, which the Workshop doesn't have (`result` 9), then anonymized. Each item keeps only `publishedfileid`, `result`, `title`, `tags`, `time_updated`, `file_size` and `hcontent_file`: no descriptions, preview links or creator ids.
- Its `time_updated` values change when an author updates an item, so a later capture may differ there.

## Goldens

`Goldens/` holds the golden files of the user's own Wine Skyve run of 2026-11-26: the files Skyve wrote, from before to after each operation, which the changed-state tests compare the app's writer against. They are anonymized with the same mapping and `.enabled` recomputation as the fixtures, never by running this app's writer. One command captures them from the run's snapshots in `~/Documents/skyve-macos-gate/` into a new temporary folder, as real data to anonymize before anything is copied here:

```bash
tools/capture-goldens.sh
```

- Its item set is private too: the script sources `goldens-set.sh` in the gate folder (or `$SKYVE_GOLDENS_SET`).
- Each `Goldens/<snapshot>/` is one snapshot: its `GameData/` (the Skyve folder, `userGameState.cgs`, `LoadingScreenModRevisited.xml` and the local mods' placeholders) and its Workshop record. `Goldens/Packages/` holds the package tree every snapshot shares.
- They are captured with `capture-fixtures --snapshot`, trimmed, sanitised and recomputed like the fixtures above, to their own item set: the **Required mods**, the mods the Yo-test apply excludes, Sample Tiles 2, and a few asset packages with real and phantom exclusions.
- The operations, as snapshot pairs: applying Yo-test (`20-before-apply-yo-test` → `21-after-apply-yo-test`) and Yo back (`→ 22-after-apply-yo`); creating an empty playset, which Skyve also applied (`15-093855` → `16-093926`); renaming it (`→ 17-093936`); creating one from the game (`→ 18-094000`); including Sample Tiles 2 (`→ 19-094033`) and enabling it (`→ 20-094041`). `22-unsubscribe-queued` is `22-after-apply-yo` with Skyve's `SubscriptionTransfer.xml` after unsubscribing 2710000000.
- A later run is a subfolder named after its date, with its own `Packages/` and one `<operation>/before` and `<operation>/after` snapshot per operation, captured with `tools/capture-goldens.sh --run <date> <snapshots folder>`. `Goldens/2026-11-29/` holds excluding a DLC (`dlc-exclude`, snapshots `112417-baseline` → `113627-dlc-exclude-after`) and a launch in Skyve's simple mode (`simple-mode-launch`, `113750-simple-setting-off` → `113806-simple-after-launch`, taken after Skyve's write and before the game ran). In the DLC pair Skyve also re-saved `userGameState.cgs`, as version 3 without the version 4 section, and wrote `DlcConfig.xml` with CRLF; the test compares it with line endings aside. A Load Order Mod conversion (`lom-convert`) can't be captured: under Wine, Skyve's legacy playset folder resolves to a missing folder on the Y: drive, which Wine maps to the home folder, so it converts nothing.
- The trimmed `userGameState.cgs` goes through this app's settings-file writer like the fixture's. The byte proof for the untrimmed files, the `.cgs` included, is the live suite's run against the snapshots themselves.
