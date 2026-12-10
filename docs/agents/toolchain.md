# Toolchain facts

These cost build cycles to find, so they're written down here, grouped by topic. Add a new fact under its topic, next to its neighbours.

## Shell and the Bash tool

- **`cd` persists between Bash calls.** Start each command with the absolute worktree path, or use `git -C` and `--package-path`.
- **zsh, not bash.** The Bash tool runs zsh:
  - there is no `PIPESTATUS`, so `tools/check.sh | tail` hides the exit status. Run `tools/check.sh >/dev/null; echo $?` and read `.build/check.log`;
  - an unquoted `$files` isn't split into words. Use an array: `files=(a b); cmd "${files[@]}"`.
- **APFS here ignores case.** A new file whose name differs from an existing one only in case replaces it, and the first build error then points at the wrong file. Check with `ls` before creating a file next to one with a similar name.
- **Big copies are cheap.** `FileManager.copyItem` clones on APFS, so a live-suite copy of the whole Workshop folder is fast and takes no space.

## Building

- **macOS 27 needs tools-version 6.4.** `.macOS(.v27)` in `Package.swift` needs `swift-tools-version: 6.4`.
- **SwiftPM caches the manifest.** Gate optional targets on an environment variable (the live suite uses `SKYVE_LIVE=1`), never on whether a folder exists.
- **The `.pbxproj` is the only project source.** The Xcode project was generated once with xcodegen 2.48, using synchronized folders, and `project.yml` was then deleted. Don't regenerate it. Add app files to the synchronized `App/` folder.
- **Reading compile errors.** A failed `swift build` or `swift test` prints the multi-kilobyte driver command line for each file, which buries the error. Filter it, for both:
  - `swift build 2>&1 | grep error: | grep -v "Command line"` keeps only the diagnostics;
  - `swift test 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^/.*error:|✘'` prints only the file:line errors and the failing tests.
- **xcodebuild noise.** `xcodebuild -quiet` sometimes prints `error: the following command failed with exit code 0 but produced no further output` on a successful build. It can show up in `check.sh`'s failure summary next to a real failure. Ignore it; the exit status decides.
- **Release-only warnings.** Release builds the whole module at once and warns where Debug doesn't, such as a trailing closure in a `guard`. `tools/check.sh` builds Release once with `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`, which also reaches the `SkyveCore` package; as errors, a warning is never cached as a finished build. `tools/build-app.sh --release` builds Release on its own.
- **Where the team id is.** The personal signing team id is the OU in the certificate subject, not the parenthesised id in the certificate name.
- **Per-worktree bundle id.** Debug builds take `com.thedevdavid.skyve-macos$(SKYVE_BUNDLE_SUFFIX)`; Release keeps `com.thedevdavid.skyve-macos`. Xcode builds use `.debug`, so they don't register an App ID per worktree with the personal team. `tools/build-app.sh`, which `tools/check.sh` and `tools/screenshots.sh` call, sets `.debug.<worktree folder>` and prints the app's path, so parallel worktrees' apps and windows don't collide. `open -n <app>` starts your own build; send a link to it with `open -b com.thedevdavid.skyve-macos.debug.<worktree folder> 'skyve-macos://…'`, because a plain `open` picks any app that claims the scheme. Stop your instance by pid, never by name.
- **`//` in an xcconfig starts a comment.** Write a URL as `https:/$()/host/path`.

## Swift

- **No lookbehind in Swift `Regex`.** Use a capture group instead. Lookahead works.
- **Regex literals.** A literal can't start with a space (`/  "\d+"/` is a parse error), so use `#/  "\d+"/#`. `static let x = /…/` isn't concurrency-safe under Swift 6; use `static var x: Regex<…> { /…/ }`.
- **Tabs in raw strings.** In `#"…"#`, `\t` is two characters. A tab is `\#t`.
- **Typed throws.**
  - Inside a `Task {}` closure, or an `async` function without typed throws, `do { try f() } catch` gives `any Error` even when `f` throws a concrete type. Write `do throws(E) {`.
  - A closure passed to a `throws(E)` parameter needs its full signature, `{ (core: Core) async throws(E) in … }`. Otherwise it infers `any Error` and fails with "invalid conversion of thrown error type".
  - `Result.mapError` can't wrap an `async` throwing call. Use a small `do`/`catch` helper that rethrows as the area's error.
- **`@Sendable` closures can't set an outer `var`.** Return the value from the helper instead.
- **Overloaded inits in `map`.** `.map(WorkshopID.init)` over `[UInt64]` crashes the type checker. Write the closure: `.map { WorkshopID(rawValue: $0) }`.
- **Dates in JSON.** `JSONEncoder`'s `.iso8601` and `.secondsSince1970` strategies don't round-trip `Date` exactly. Use `.deferredToDate` when equality matters.
- **No closure in a SwiftUI `@Entry`.** Storing a closure in an `@Entry` environment value warns that dependents may update every time, since closures aren't comparable. Store an `Equatable` value with `callAsFunction`, as `ShownPath` does.

## Testing

- **`#expect` with key paths.** `#expect(xs.allSatisfy(\.flag))` fails with "call can throw" and no source line. Use a closure instead: `allSatisfy { $0.flag }`.
- **Hold temporary fixtures in a `let`.** `try await Fixture().core.someCall()` frees the fixture first, and its `deinit` deletes the folder the call reads.
- **FSEvents: map files, not folders.** In `WatchedPlaces`, map file paths only. FSEvents reports each file when its folder is created or removed, and it can deliver events from just before the stream started. Tests must not assert an absence on the first batch.
- **`tools/check.sh` output.** The full log is in `.build/check.log`. On failure the `✘` and `error:` lines are printed again at the end, so `| tail` shows which test failed.
- **Break a new check on purpose once.** Plant the thing it forbids and see it go red before trusting it.

## Seeing and running the app

- **Prefer screenshots to computer use.** To check what the app shows, run `tools/screenshots.sh` (`--live` for the live folders). It captures the real window with `screencapture`, so whatever runs it needs Screen Recording permission (Privacy & Security ▸ Screen & System Audio Recording); without it the run fails with `notCaptured`. Only clicking through a flow, such as a save panel, needs computer use.
- **How the screenshots work.** `tools/screenshots.sh` builds the Debug app and runs it with `-SkyveScreenshots <folder>` and, unless `--live`, `-SkyveFixtures <copy>` (`App/FixtureSetup.swift`). It writes `.build/screenshots/<section>.png` for every sidebar section, then `playsets-<tab>.png` for each playset tab after the first, `mods-load-order.png` and `troubleshooting-round.png`, then quits. The menu bar's menu isn't captured: nothing can open it without a click.
  - `--section "Workshop updates"` writes one section (with its tabs, for Playsets). The script exits non-zero on an unknown section name.
  - By default it opens a temporary copy of `SkyveCore/Fixtures` with nothing running and Steam answered from the recorded response. Paths show as the fixtures name them, `/Users/fixture/…`, through `Roots.shownPath(of:)`. `--live` opens the live folders read-only; never commit those PNGs.
  - The run opens a window and becomes the active app for its length, so it takes the keyboard from whoever uses the screen. An app that may not activate (`.prohibited`) gets no SwiftUI window at all, and an `.accessory` one still activates. That is also why `tools/check.sh` doesn't run it: run it yourself after a change to the app, which catches a crash at launch or in a section that no build does.
  - The screenshots are the real window at 1200×760, glass included, in the Mac's current appearance. macOS doesn't let the run take focus from the app in front, so the window often draws as inactive.
- **A Debug run on the live folders writes.** Since writes shipped, a plain Debug run of the app writes the live game data unless its Read-only mode setting is on; only a `tools/screenshots.sh --live` run always refuses. A `-SkyveFixtures` run always allows writes on the folder it is given, so point it at a copy, never `SkyveCore/Fixtures`.
- **Saving the log bundle without the panel.** A Debug build run as `<app>/Contents/MacOS/skyve-macos -SkyveSaveLogBundle <file>` (with `-SkyveFixtures <copy>` for fixtures) does what Save Log Bundle… does after the save panel, prints `saved <path>` and quits, before the app's model starts, so it reaches no network. The fixtures have no game log; put one in the copy's `Logs/Unity/Player.log` to check the redaction.
- **App logs.** `log show` doesn't return the app's `Logger` output. Run the binary directly: `OS_ACTIVITY_DT_MODE=1 <app>/Contents/MacOS/skyve-macos <args> > log 2>&1 &`. This also tests the command-line options without Launch Services.
- **Computer-use grants are per bundle id,** and `tools/build-app.sh` takes the bundle id from the worktree folder name. To compare against a control build without a new grant, check `origin/main` out detached in the same worktree, build it, then check the branch out again. Commits before 4540a9c hardcode the bundle id: build them with `xcodebuild … PRODUCT_BUNDLE_IDENTIFIER=com.thedevdavid.skyve-macos.debug.<your worktree folder>`.
- **No accessibility modifier directly on a `LabeledContent`.** With an `.accessibilityLabel` on the inspector's DLL `LabeledContent`, the app crashed with "Thread stack size exceeded" once an accessibility client read the inspector a few times; the stack loops through `AccessibilityNode.accessibilityLabel()` and AppKit's label override (#43). Removing that one modifier stopped it: 24 walks survived where the build without the fix crashed on the second. Put extra words in the label's visible text instead. The inspector's playset links, a `Button` whose label is a `LabeledContent` with the label and hint on the `Button`, were on screen in those 24 walks.
- **Accessibility crash repro.** Build with `tools/build-app.sh`, run it against the live folders, open Mods with the inspector shown, and select rows one after another while an accessibility client (VoiceOver, or computer use's `app_screenshot`, which walks the tree) reads the window after each. A recursion shows up as an `.ips` in `~/Library/Logs/DiagnosticReports/` whose stack repeats `AccessibilityNode`. Hiding the inspector is a quick control.

## Git, worktrees and GitHub

- **One state-changing git command per call.** Run each `stash`, `rebase`, `reset`, `checkout` and `add` in its own call, and never chain `git add && git rebase --continue` after a scripted fix. A failed fix then commits conflict markers, and the stash stack is shared by every worktree.
- **Don't `git checkout <file>` to undo an experiment** in a file with other uncommitted changes; it reverts them too.
- **Build before continuing a rebase.** A rebase can merge cleanly and still not compile, for example when two slices add the same helper, or when one renames something the other's app code names. Run both `swift build --build-tests --package-path SkyveCore` and `tools/build-app.sh` before `git rebase --continue`.
- **`gh pr merge --delete-branch` in a worktree** prints a local-delete failure after the merge has succeeded. Check `gh pr view --json state` instead of re-running it.
- **`gh pr merge` can return a 504,** then "Merge already in progress" on a retry. The merge still finishes: wait, then check `gh pr view --json state`.
- **Skills in started sessions.** `mattpocock-skills:implement` (blocked by `disable-model-invocation`) and `mattpocock-skills:retro` (reported as an unknown skill) can't be invoked by an agent. Read their `SKILL.md` by path and follow it.

## The game, Skyve and their files

- **Verify format claims first.** Check claims about file formats against a live copy before building on them. The live `userGameState.cgs` is version 4, with a sixth section of 8-byte values.
- **Reading the game's own behaviour.** `monodis` the managed DLLs (`Cities.app/Contents/Resources/Data/Managed/ColossalManaged.dll` and `Assembly-CSharp.dll`) into a scratch file and grep the IL. Never pipe a caller search through `head`: a cut-off list looks complete.
- **`appinfo.vdf`'s version** is the magic's low byte read as hex (`0x29`), not decimal 29.
- **Upstream source is checked out read-only** at `../upstream/Skyve` and `../upstream/Skyve-CS1`, relative to the repo root. Read it for behaviour only; never copy from it.
- **Upstream isn't the version that wrote the live files.** The upstream checkout is one shallow commit, and some enums in it differ from the live `CompatibilityDataCache.json`. Trust the live data's values.
- **Hand-edited playsets.** Playsets edited outside Skyve can have bare LF line endings or a trailing newline. A byte-identical round trip is only guaranteed for files Skyve wrote.

## Releasing

- **Sparkle is the app's only package.** It's a remote package reference on the app target, pinned in `skyve-macos.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`; commit that file when the pin changes. A cold build in a new worktree fetches it from GitHub. Its tools (`generate_keys`, `generate_appcast`, `sign_update`) are under `<derived data>/SourcePackages/artifacts/sparkle/Sparkle/bin/`. `generate_keys` with no flags creates a keychain item; only `-p` is read-only.
- **Release dry run.** `tools/release.sh --dry-run` archives Release into `.build/release/` with an ad-hoc signature (`CODE_SIGN_IDENTITY=-`, no team), so the Hardened Runtime and entitlement checks run on a real signature without a certificate.

## Accessibility from inside the app

`App/UnlabeledControls.swift` reads the app's own window through `AXUIElement` against its own process, which needs no Accessibility permission. AppKit's `accessibilityChildren()` gives SwiftUI's controls as empty nodes, so it can't be used for this. Make every `AXUIElement` call on the main thread: AppKit answers them on the calling thread, and off the main thread the app crashes with an autolayout thread assertion.
