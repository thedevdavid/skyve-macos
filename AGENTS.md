# Agent Guidelines

skyve-macos is a native macOS mod manager for Cities: Skylines 1 that replaces running Skyve under Wine/CrossOver while staying compatible with it. Read [CONTEXT.md](CONTEXT.md) for the vocabulary and [docs/DECISIONS.md](docs/DECISIONS.md) for the agreed design before working here.

## Agent skills

### Issue tracker

Issues live in the GitHub Issues of `thedevdavid/skyve-macos`, used through the `gh` CLI. See `docs/agents/issue-tracker.md`.

PRs go into `main`, the one long-lived branch and the default, so "Closes #N" in a PR closes the issue when it merges.

### Triage labels

The five default label names: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `CONTEXT.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## Layout

- `skyve-macos.xcodeproj` holds the app target. Its `App/` folder is a synchronized folder group, so a new SwiftUI file goes into `App/` without editing the `.pbxproj`. The app holds only SwiftUI; all domain logic is in the core. App models take the roots, the process probe and the Steam client from `AppSetup.current` and never build their own, so a Debug screenshot run on the fixtures never reaches the network.
- `SkyveCore/` is the local Swift package for the core (Swift 6, macOS 27, no third-party dependencies):
  - `Sources/SkyveCore/Core.swift` is the one entry point, `Core.open(roots:processProbe:)`. It is frozen: don't add area code or stored members there. New state goes through a member it already holds, such as `writeGate`.
  - Each area has its own folder holding a `Core+<Area>.swift` extension and its result type. Put a new area's files, including its internal formats, in its own folder, and add it to this list on its own line. Shared internals that the fixture tool needs use `package` access, not `public`.
    - `ApplyPreview/`: the **Apply preview**, **Apply** (`Core.apply(playsetNamed:)`) and the **Pending apply** (`Core.pendingApply()`, `Core.pendingApplyUpdates()`).
    - `Cleanup/`: the cleanup and cache-reset preview, moving what it lists to the Trash (`Core.cleanUp(_:trash:)`), and Skyve's cleanup after a stub run (`Core.stubRunPlan(steamApp:)`, `Core.cleanUpAfterStubRun(startedAt:packageCleanup:trash:)`).
    - `Changes/`: the FSEvents change stream.
    - `Coexistence/`: Skyve.exe and game process state. Every `coexistenceUpdates()` stream of one core shares one Skyve-folder watcher and one process watcher (`CoexistenceBroadcast`, held by the write gate).
    - `Compatibility/`: the **Compatibility snapshot** and **Compatibility report**, the report's actions (`Core.performCompatibilityActions(_:scope:)`), which write only through playset edits and the **Subscription queue**, the dashboard's counts (`CompatibilityReport.summary(in:)`), and importing another player's report.
    - `Cupertino/`: the **Cupertino report**, and the **Fix catalog** read from the installed `Cupertino.dll` (through `AssemblyMetadata.embeddedResource(named:contentsOf:)` in `Library/`).
    - `Dlc/`: the DLC list and a playset's DLC choices (`DLCList.choices(for:)`), `appinfo.vdf`, excluding DLCs in `DlcConfig.xml` (`Core.setDLCsExcluded(_:_:)`), and the Steam store's keyless `appdetails` (`Core.refreshDLCStoreDetails(_:using:now:)`).
    - `Discovery/`: finding the game, Steam and the folders.
    - `DiskUsage/`: the disk space the **Game data folder** and the **Workshop folder** take, split as Skyve's dashboard splits it.
    - `FirstRun/`: the old Load Order Tool's leftovers for the first-run sheet (`Core.loadOrderToolLeftovers(in:)`), only read.
    - `GameChanges/`: Skyve's OverrideGameChanges, writing back the **Enabled** flags of the **Current playset** after the game changed them (`Core.overrideGameChanges()`), `userGameState.cgs` only.
    - `GameState/`: the **Game-side files** (the `.cgs`, `ModConfig.xml`, `AssetConfig.xml` and `DlcConfig.xml` formats).
    - `IncludedEnabled/`: Skyve's simple mode, **Enabled** exactly when **Included** (`Core.matchEnabledToIncluded()`, `Core.excludeDisabledMods()`), and Wine Skyve's AdvancedIncludeEnable setting.
    - `Launch/`: the launch command, the `skyve-macos://` links and the command-line options.
    - `Logs/`: the logs, the game log's issues, the redacted log bundle, the app's own log, and the traces of a `.log` or `.zip` the player opens (`Core.logTraces(in:)`, through `ZipReader`).
    - `Library/`: **Packages**, **Mods** and **Assets** with their states, moving them to the Trash (`Core.moveToTrash(_:trash:)`), their Workshop authors (`Core.workshopAuthors()`) and the Mods and Assets search (`LibrarySearch`).
    - `LoadOrder/`: the **Load order** and what the **Compatibility snapshot** says each mod needs.
    - `Notifications/`: the dashboard's notification centre: the **Packages** new or updated since the app last ran, the installed copies of the **Companion mod** and the Load Order Tool's mods, and the Companion mod's asset cache.
    - `Playsets/`: **Playsets** and the **Current playset**: reading them, which packages a playset includes (`PlaysetMembership`), editing them (`Core+PlaysetEditing.swift`), importing (`Core+PlaysetImport.swift`), exporting (`Core+PlaysetExport.swift`), and converting Load Order Mod playsets (`Core+LoadOrderModPlaysets.swift`).
    - `Steam/`: the one client for Steam's public, keyless Web API, and the one stored copy of its item details (`SteamDetailsStore`) that `Workshop/` and `Compatibility/` both read.
    - `Troubleshooting/`: the **Troubleshooting session**, each round an **Apply** through `ApplyPreview/`.
    - `UnityProfiler/`: the Unity profiler and Debug Mono launch options, which both run Unity's development player: importing Unity 5.6.7f1's player (`Core.importUnityDevelopmentPlayer(fromUnity:)`) and, before a launch (`Core.setUpGamePlayer(unityProfiler:debugMono:)`, which `Core.launch` calls first), swapping it in or back, checked by hash, with Debug Mono's debugger switch in the player's `PlayerConnectionConfigFile`.
    - `Workshop/`: **Out of date**, the **Subscription queue** (`Core.changeSubscriptionQueue(_:keepingQueued:)`) with Subscribe All and Unsubscribe All, the Steam commands, lists of Workshop ids from a collection, a file or the clipboard (`Core.workshopIDList(_:using:)`, whose `GetCollectionDetails` is the one Steam call outside `Steam/`), and moving the folders of items queued to unsubscribe to the Trash (`Core.moveUnsubscribingToTrash(_:trash:)`).
    - `Writing/`: the write gate.
  - Every change to the game's or Skyve's files goes through a `WriteGate` member, never `FileManager` in an area; a store in app storage writes through `writeToAppStorage`, or `replaceAppStorageFolder` for a whole folder. Before adding or changing any write, move, removal, export or app-storage store, read `docs/agents/write-gate.md`.
  - `Tests/SkyveCoreTests/` tests only what the entry point exposes, opened on the fixture roots (`FixtureLayout.roots(in: FixtureLayout.committedFolder)`, whose files name the roots by their `/Users/fixture` paths through `Roots.gamePaths`) with `Support/FakeProcessProbe.swift`. Name each test in `CONTEXT.md` terms, and keep one test file per area, named `<Area>Tests.swift`; `SourceRulesTests` checks this, and lists the areas tested under another name. Tests that change files, such as the change-stream tests, open the core on `Support/TemporaryRoots.swift` or `Support/TemporaryFixtures.swift` instead (`Support/ImportedFixtures.swift` adds app storage with the Compatibility snapshot imported, and edits that imported copy), and wait on streams with the time-limited helpers in `Support/AsyncWaiting.swift`. The one exception to the fake probe is the narrow `SystemProcessProbe` test in `CoexistenceTests`.
  - `Sources/live-apply/` is the live apply test's one command (`swift run --package-path SkyveCore live-apply --playset <name> [--write]`), Debug-only and never part of the app. It is the one core-package source outside `WritePolicy.swift` that may pass the allowing policy, only inside its `#if DEBUG`, which `SourceRulesTests` checks.
  - `Sources/FixtureSupport/`, `Sources/capture-fixtures/` and `Tests/FixtureSupportTests/` hold the fixture tool, the fixture leak check and `SourceRulesTests`, the checks on the repository's own sources that a build can't make: the app's write policy comes only from its **Read-only mode** setting, `App/FixtureSetup.swift` opens every fixture root, only `Writing/` removes files, the core has no package dependencies, every area has a test file, no identifier in `Sources/SkyveCore/` or `App/` uses a word `CONTEXT.md` marks _Avoid_, and no numeric literal in `App/` sets a `.padding(`, `spacing:`, `.frame(` or `Spacer(minLength:`, so the app's spacing is the system's (`Form` and `Table` insets, default `padding()`, `.scenePadding()`). The avoided-words check allows a few common words and the identifiers that name an outside format, and the spacing check a window's or sheet's size; add to their lists only with a reason.

## Shared files

Several slices touch these files. Each batch issue names which slice owns each of them; others change them only as plumbing. When rebasing, keep both sides' changes:
- `SkyveCore/Package.swift`;
- `Roots.swift`, `GamePaths.swift` and `Roots+StandardLocations.swift` (every root must be set there);
- `FixtureLayout` and `FixtureCapture`;
- `Roots.appStorage`, `Steam/`, `Fixtures/SteamWebAPI/` and `SteamWebAPI.recordedFields`;
- `App/AppModel.swift` and `App/SidebarSection.swift`: a sidebar section keeps its own state in its own files. `AppModel` gets only what an exhaustive `switch` forces, and `SidebarSection` one case per section;
- `AGENTS.md`.

To promise unchanged behaviour, say "the tests keep their names and expectations; only fakes and plumbing change". That is the promise a refactor can keep.

## Tests

A test may build the `Roots` it passes to `Core.open`. It asserts on what the core returns, on the fakes it was handed, and on the temporary folders it was opened on.

A test that waits for a golden file from the user's own Wine Skyve run is written as `@Test(.disabled("Pending: <which golden file>"))`, so `grep -rn 'Pending:'` lists every golden file still owed.

## Check

Run `tools/check.sh` before every commit and PR; it needs SwiftLint (`brew install swiftlint`). Toolchain gotchas are in `docs/agents/toolchain.md`. It checks that every folder under `Sources/SkyveCore/` is in the area list above, builds the package, runs every test, builds the app with signing turned off (`tools/build-app.sh`), fails on any compiler warning, builds the app again in Release with warnings as errors (whole-module builds warn where Debug doesn't), and runs SwiftLint from `.swiftlint.yml`: its style rules, and `swiftlint analyze` for unused declarations. Each rule turned off there says why, and a false positive is silenced on its line with `// swiftlint:disable:this <rule> - <reason>` at the end of its line. It ends with a short summary to read instead of the full log in `.build/check.log`; on failure the failing tests and errors are printed after it.

Releases are built by `tools/release.sh` (`--dry-run` without a certificate); see `docs/RELEASING.md`. After merging to `main`, reinstall `/Applications/skyve-macos.app` from `.build/release/export/skyve-macos.app`, quit any stale Debug copies, and judge UI work against the installed app or `tools/screenshots.sh` at `1530×961` (and `--size 1000x640`).

To see the app, run `tools/screenshots.sh`: it writes a PNG of every sidebar section, each playset tab, the **Load order**, and a **Troubleshooting session** round, from the fixtures, by capturing the real window with `screencapture`, so it needs Screen Recording permission. Paths show as the fixtures name them (`/Users/fixture/…`). `docs/screenshots/` holds a committed set from the fixtures; never commit a `--live` PNG.

## Review

Reviewers read `CODING_STANDARDS.md` before a PR into `main` merges.

## Fixtures

- `SkyveCore/Fixtures/` holds the four roots and the optional CrossOver bottles root; see its `README.md`. They are anonymized copies: every third-party Workshop id and name is mapped to a synthetic one by one private mapping, kept outside the repo, with the `.enabled` keys recomputed for the mapped paths. The Companion mod, Harmony, Patch Loader, the game and its own mods, Cupertino and the DLCs keep theirs. Never commit a real third-party id or name.
- Live data is copy-only. `tools/capture-fixtures.sh` captures the whole fixture tree into a temporary folder; the item set it sources is private (`$SKYVE_FIXTURE_SET`, default `~/Documents/skyve-macos-gate/fixture-set.sh`). Its output is real data, a starting point and not a byte-for-byte reproduction: anonymize it with the private mapping before anything is committed. Under it, `swift run --package-path SkyveCore capture-fixtures --workshop-id <id>` copies from the live folders into a new temporary folder, rewrites the home path to `/Users/fixture` and replaces Steam user ids. It refuses to write inside a live folder. Review its output before copying anything into `SkyveCore/Fixtures/`. Tests and `tools/check.sh` never run it.
- The capture rewrites `userGameState.cgs` rather than copying it: it recomputes each `.enabled` key for the rewritten mod path, keeps keys only for the captured Workshop packages and the local and game mods, keeps only Workshop asset metadata strings (never the Paradox account ids), and trims the rest to a sample.
- Fixture files are byte-exact. `.gitattributes` marks `SkyveCore/Fixtures/**` as `-text` so no line endings are converted.
- `CommittedFixturesTests` fails if any fixture contains a `/Users/` path other than `/Users/fixture`, the current username, a Steam user id, a Steam account id, or a Paradox account entry, and if any real id or name of the retired, pre-anonymization item set comes back (`RetiredItems.committedFixtures` in `FixtureSupport`, held only as SHA-256 digests).
- Golden files for changed-state bytes come only from the user's own Wine Skyve run. Never produce them with this app's writer; mark such tests pending until they exist. The one exception is the anonymization: the committed goldens are transformed from the captured bytes with the same private mapping and `.enabled` recomputation. The run of 2026-11-26 is in `SkyveCore/Fixtures/Goldens/`, captured from its snapshots by `tools/capture-goldens.sh` (`capture-fixtures --snapshot`, with a private item set, `$SKYVE_GOLDENS_SET`, default `goldens-set.sh` in the gate folder); tests open a snapshot through `Support/Goldens.swift`. Where the app differs from Skyve on purpose is in `docs/DECISIONS.md`.
- `SkyveCore/Tests/LiveFixtures/` (ignored by git) is for the live suite that copies live files to a temporary folder. It is never committed. `Package.swift` adds it as the `LiveFixtures` target only when `SKYVE_LIVE=1`. A live test opens the core on `LiveClone(of:)` from `FixtureSupport`: an APFS clone of the live folders in the fixture layout, with the live `GamePaths`, its own app storage and no bottles. No live tests are kept between sessions: write the ones a task needs into `Tests/LiveFixtures/`, and they go when the worktree does.
- `SteamWebAPI/GetPublishedFileDetails.json` is a real Steam response recorded by the capture (`--steam-details`), cut to the fields the core reads. Tests send it through `Support/RecordedSteamWebAPI.swift`; they never reach the network.
- Test assemblies for the metadata reader are built from our own C# in `SkyveCore/FixtureAssemblies/` with its `build.sh`; commit both the source and the DLLs.
