# Releasing

skyve-macos ships outside the Mac App Store: a Developer ID-signed, notarized app with no sandbox and the Hardened Runtime, with Sparkle embedded for updates later. `tools/release.sh` does the whole release.

## Where the settings live

- **`Config/LastRelease`** holds the build number of the last real release. `tools/release.sh` refuses a `CURRENT_PROJECT_VERSION` that isn't higher, and writes the new build number there once a release is done.
- **`App/AppIcon.icon`** is the app icon, an Icon Composer document: the skyline in front, the two plates behind it, on a blue gradient from #2E7DF6 to #1340A8, with glass and translucency left to the system. Its layer SVGs are kept in `Design/AppIcon/`. Open it in Icon Composer (in Xcode's Applications) to change it.
- **`Config/App.xcconfig`** is the one place for:
  - the version players see (`MARKETING_VERSION`);
  - the build number Sparkle compares (`CURRENT_PROJECT_VERSION`);
  - the Sparkle feed (`SPARKLE_FEED_URL`) and public key (`SPARKLE_PUBLIC_ED_KEY`).
  
  Both the Debug and Release configurations of the app target read it, and `Config/Info.plist` passes the Sparkle settings on as `SUFeedURL` and `SUPublicEDKey`.
- **The Release configuration** has the base bundle id `com.thedevdavid.skyve-macos`, no App Sandbox, the Hardened Runtime, and no entitlements file. Sparkle needs no entitlements outside the sandbox. Debug builds keep their `.debug` suffix (see `docs/agents/toolchain.md`).
- **Signing** uses the personal team, `DEVELOPMENT_TEAM` in the project. Xcode builds sign with Apple Development. Only `tools/release.sh` signs with Developer ID, through Xcode-managed signing.
- **Sparkle** is the app target's only package dependency, pinned in `skyve-macos.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`. `SkyveCore` has none.
- **The updater** starts only in a Release build with both Sparkle settings set. Debug builds, screenshot runs and a Release build without a feed never check for updates, and their "Check for Updates…" item stays disabled.

## One-time setup

Nothing here is in the repo, and nothing secret ever goes into it.

1. **Sign in to Xcode** with the Apple ID of the personal team (Settings → Accounts). The team is a paid Individual membership (RR4ML25BU4), so its account holder can sign with Developer ID and notarize.
2. That's all for a release. `tools/release.sh` signs with Xcode-managed Developer ID signing (`-allowProvisioningUpdates`) and notarizes through the same account (`xcodebuild -exportArchive` with `destination: upload`, then `-exportNotarizedApp`). No certificate file, `notarytool` profile or app-specific password is needed. Xcode keeps the Developer ID key in Apple's cloud signing service, so `security find-identity` doesn't list it.

### Later: Sparkle updates

The app embeds Sparkle, but updates are off until both `SPARKLE_FEED_URL` and `SPARKLE_PUBLIC_ED_KEY` are set in `Config/App.xcconfig`. Both stay empty until a public host is picked; nothing in the repo names one. Until then a release is the notarized zip and DMG, and `tools/release.sh` skips the appcast. To turn updates on:

1. **Keys.** Run `tools/release.sh --dry-run` once to fetch Sparkle's tools into `.build/release/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/`, then run `generate_keys` from there. It keeps the private key in the login keychain and prints the public key; put that into `SPARKLE_PUBLIC_ED_KEY`. Back up the private key with `generate_keys -x <file>` into a password manager, never the repo.
2. **A host.** Pick one public HTTPS folder that serves `appcast.xml`, every release's zip and its `.html` notes side by side, such as a static site, an object storage bucket or a public repository's raw files. While this repository is private its GitHub Releases can't serve them. The zips must stay there for as long as an older copy may update from them.
3. **The feed.** Set `SPARKLE_FEED_URL` to that folder's `appcast.xml`. In an xcconfig `//` starts a comment, so write `SPARKLE_FEED_URL = https:/$()/host/path/appcast.xml`. The zips' URLs default to the same folder; pass `--download-url-prefix <url>` if they live elsewhere.
4. **Publishing.** After each release, upload the updates folder (`dist/updates/`, or `--updates-dir <folder>`): `appcast.xml`, the new zip and its notes. `generate_appcast` signs each zip with the private key and embeds its notes.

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
5. **Dry run.** Run `tools/release.sh --dry-run`. It checks the build number against `Config/LastRelease`, builds a Release archive with an ad-hoc signature, checks the bundle id, version, icon, architecture, Hardened Runtime and entitlements, and writes the zip, its notes and an ad-hoc signed DMG. It records nothing.
6. **Release.** Run `tools/release.sh`. It archives the Release build with Developer ID, submits it for notarization through Xcode's account, waits, exports the stapled app, and checks it with `stapler` and Gatekeeper. In `.build/release/` it writes:
   - `skyve-macos-<version>-<build>.zip`, the Sparkle enclosure;
   - `skyve-macos-<version>-<build>.html`, the release notes from `App/ReleaseNotes.json`, named as `generate_appcast` expects;
   - `skyve-macos-<version>-<build>.dmg`, the app and an Applications link, for a first download (signed and notarized as above when it can be).
   
   With Sparkle set up it also adds the zip and its notes to `appcast.xml` in the updates folder (`dist/updates/`, or `--updates-dir <folder>`). It keeps the `.xcarchive` and its dSYMs in `dist/archives/<version>-<build>/` (git-ignored), for symbolicating crash reports from that build, and writes the build number to `Config/LastRelease`.
7. **Commit and tag.** Commit `Config/LastRelease`, then tag that commit `v<version>`.

## Troubleshooting

- **Signing fails with no team or account.** Sign in to Xcode with the personal team's Apple ID (Settings → Accounts).
- **Notarization doesn't finish.** `.build/release/export-notarized.log` has Xcode's last answer; the Organizer window shows the submission and its log.
- **The update isn't offered.** Check that the new build number is higher than the installed one, and that the hosted `appcast.xml` is the new one.
- **"Check for Updates…" is disabled.** The build is a Debug build, or `SPARKLE_FEED_URL` or `SPARKLE_PUBLIC_ED_KEY` is empty.
