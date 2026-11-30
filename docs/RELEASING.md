# Releasing

skyve-macos ships outside the Mac App Store: a Developer ID-signed, notarized app with no sandbox and the Hardened Runtime, with Sparkle for updates from a feed on GitHub Pages. `tools/release.sh` does the whole release.

## Where the settings live

- **`Config/LastRelease`** holds the build number of the last real release. `tools/release.sh` refuses a `CURRENT_PROJECT_VERSION` that isn't higher, and writes the new build number there once a release is built, before it is published.
- **`App/AppIcon.icon`** is the app icon, an Icon Composer document: the skyline in front, the two plates behind it, on a blue gradient from #2E7DF6 to #1340A8, with glass and translucency left to the system. Its layer SVGs are kept in `Design/AppIcon/`. Open it in Icon Composer (in Xcode's Applications) to change it.
- **`Config/App.xcconfig`** is the one place for:
  - the version players see (`MARKETING_VERSION`);
  - the build number Sparkle compares (`CURRENT_PROJECT_VERSION`);
  - the Sparkle feed (`SPARKLE_FEED_URL`) and public key (`SPARKLE_PUBLIC_ED_KEY`).
  
  Both the Debug and Release configurations of the app target read it, and `Config/Info.plist` passes the Sparkle settings on as `SUFeedURL` and `SUPublicEDKey`.
- **The Release configuration** has the base bundle id `com.thedevdavid.skyve-macos`, no App Sandbox, the Hardened Runtime, and no entitlements file. Sparkle needs no entitlements outside the sandbox. Debug builds keep their `.debug` suffix (see `docs/agents/toolchain.md`).
- **Signing** uses the personal team, `DEVELOPMENT_TEAM` in the project. Xcode builds sign with Apple Development. Only `tools/release.sh` signs with Developer ID, through Xcode-managed signing.
- **Sparkle** is the app target's only package dependency, pinned in `skyve-macos.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`. `SkyveCore` has none.
- **The updater** starts only in a Release build with both Sparkle settings set. Debug builds and screenshot runs never check for updates, and their "Check for Updates…" item stays disabled.

## One-time setup

Nothing here is in the repo, and nothing secret ever goes into it.

1. **Sign in to Xcode** with the Apple ID of the personal team (Settings → Accounts). The team is a paid Individual membership (RR4ML25BU4), so its account holder can sign with Developer ID and notarize.
2. That's all for a release. `tools/release.sh` signs with Xcode-managed Developer ID signing (`-allowProvisioningUpdates`) and notarizes through the same account (`xcodebuild -exportArchive` with `destination: upload`, then `-exportNotarizedApp`). No certificate file, `notarytool` profile or app-specific password is needed. Xcode keeps the Developer ID key in Apple's cloud signing service, so `security find-identity` doesn't list it.

### Sparkle updates

Updates are on: `Config/App.xcconfig` sets `SPARKLE_FEED_URL` to `https://thedevdavid.github.io/skyve-macos/appcast.xml` and `SPARKLE_PUBLIC_ED_KEY` to the public key. The repository is public, and GitHub Pages serves the feed from its `gh-pages` branch: `appcast.xml`, every release's zip and its `.html` notes side by side. The zips stay there for as long as an older copy may update from them.

1. **The key.** Sparkle's private EdDSA key is in the login keychain, where `generate_keys` put it, and is backed up privately, never in the repo. On a new Mac, run `tools/release.sh --dry-run` once to fetch Sparkle's tools into `.build/release/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/`, then import the backup with `generate_keys -f <file>`. `generate_appcast` signs each zip with it.
2. **`gh`.** `--publish` creates the GitHub release through the `gh` CLI, signed in with `gh auth login` to an account that can push to `thedevdavid/skyve-macos`.
3. **The feed URL.** In an xcconfig `//` starts a comment, so it is written `SPARKLE_FEED_URL = https:/$()/thedevdavid.github.io/skyve-macos/appcast.xml`. The zips' URLs default to the same folder; `--download-url-prefix <url>` changes that.

### Optional: signing and notarizing the DMG

Xcode's export signs and notarizes the app only. The DMG holds that notarized, stapled app, so Gatekeeper accepts the app either way. To sign and notarize the DMG too:

1. In Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates, add a Developer ID Application certificate, so its key is in the login keychain. `tools/release.sh` signs the DMG with it when `security find-identity -v -p codesigning` lists it for the team.
2. Store a `notarytool` profile once with `xcrun notarytool store-credentials <name>` (an App Store Connect API key or an app-specific password), and pass `--notary-profile <name>` to `tools/release.sh`. The DMG is then notarized and stapled.

Without them the DMG is left unsigned and the script says so.

## Releasing a version

1. **Version.** Raise `CURRENT_PROJECT_VERSION` in `Config/App.xcconfig` above the build in `Config/LastRelease` for every release, even a rebuild of the same version. Sparkle offers an update only when its build number is higher than the installed one, and `tools/release.sh` refuses one that isn't. Change `MARKETING_VERSION` when the visible version changes.
2. **Release notes.** Add an entry for the new `MARKETING_VERSION` at the top of `App/ReleaseNotes.json`, a few lines for the player. What's New shows it after the update, `tools/release.sh` turns it into the zip's HTML notes for the appcast, and `SourceRulesTests` fails without it.
3. **Commit.** Commit the change. A real run refuses a working tree with uncommitted changes.
4. **Check.** Run `tools/check.sh`.
5. **Dry run.** Run `tools/release.sh --dry-run --publish`. It checks the build number against `Config/LastRelease`, runs the publish checks below and reports what a real run would refuse, builds a Release archive with an ad-hoc signature, checks the bundle id, version, icon, architecture, Hardened Runtime and entitlements, and writes the zip, its notes and an ad-hoc signed DMG. It records and publishes nothing.
6. **Release.** Run `tools/release.sh --publish` from `main` as GitHub has it. Before archiving, it checks that the feed is set, `gh` is signed in, the repository is reachable, `HEAD` is `origin/main`, and the tag `v<version>-<build>` and its release don't exist yet. It archives the Release build with Developer ID, submits it for notarization through Xcode's account, waits, exports the stapled app, and checks it with `stapler` and Gatekeeper. In `.build/release/` it writes:
   - `skyve-macos-<version>-<build>.zip`, the Sparkle enclosure;
   - `skyve-macos-<version>-<build>.html`, the release notes from `App/ReleaseNotes.json`, named as `generate_appcast` expects;
   - `skyve-macos-<version>-<build>.dmg`, the app and an Applications link, for a first download (signed and notarized as above when it can be).

   It adds the zip and its notes to `appcast.xml` in the updates folder (`dist/updates/`, or `--updates-dir <folder>`). Before publishing anything, it keeps the `.xcarchive`, its dSYMs, the zip, the DMG, the notes and the built commit in `dist/archives/<version>-<build>/` (git-ignored), for symbolicating crash reports from that build, and writes the build number to `Config/LastRelease`. Then it publishes: it pushes `appcast.xml`, the zips and their notes to `gh-pages`, then creates the GitHub release `v<version>-<build>` with the zip and DMG, tagged on the built commit.

   Without `--publish` it stops once the release is kept and recorded; `tools/release.sh --publish` later publishes it.
7. **A failed publish.** Run `tools/release.sh --publish` again without changing the build number. Since `Config/LastRelease` already holds it and `dist/archives/<version>-<build>/` has the kept files, it builds nothing: it pushes the feed if `gh-pages` doesn't hold it yet and creates the release if GitHub doesn't have it, or uploads its zip and DMG again if it does. It refuses if the tag is on another commit than the one built.
8. **Commit.** Commit `Config/LastRelease`. The tag is the one `--publish` made on GitHub; `git fetch --tags` brings it here.

## Troubleshooting

- **Signing fails with no team or account.** Sign in to Xcode with the personal team's Apple ID (Settings → Accounts).
- **Notarization doesn't finish.** `.build/release/export-notarized.log` has Xcode's last answer; the Organizer window shows the submission and its log.
- **The update isn't offered.** Check that the new build number is higher than the installed one, and that `https://thedevdavid.github.io/skyve-macos/appcast.xml` is the new one. GitHub Pages can take a few minutes to serve a push to `gh-pages`.
- **"Check for Updates…" is disabled.** The build is a Debug build, or `SPARKLE_FEED_URL` or `SPARKLE_PUBLIC_ED_KEY` is empty.
