# skyve-macos

skyve-macos is a native macOS mod manager for Cities: Skylines 1. Without it, a Mac player manages mods by running Skyve under Wine or CrossOver. This app replaces that. It drives the game through the same files and the same in-game **Companion mod** that Skyve uses, so you can switch between the two and they stay compatible.

It's a personal tool. The repository is private for now.

## What it does

- Lists the installed **Packages** with their **Mods** and **Assets**, and shows which are **Included** and **Enabled**.
- Reads Skyve's **Playsets**, shows the **Current playset**, and can **Make current** another one.
- Shows an **Apply preview**, the exact change to each **Game-side file**, before any **Apply** writes the playset into them.
- Flags Workshop **Packages** that are **Out of date**.
- Shows the **Subscription queue** that the **Companion mod** processes in the game.
- Shows a **Compatibility report** from its **Compatibility snapshot** and public Steam data.
- Shows the **Cupertino report** from the Cupertino Mac-fixes mod.
- Lists the DLC, reads the game's logs, and saves a redacted log bundle.
- Launches the game with a playset, from the app, its menu bar item, `skyve-macos://` links, the `--playset <name>` and `--launch` options, or Skyve's own `-profile <name>`, `-launch` and `-noWindow`.

`CONTEXT.md` defines each term in bold.

## Requirements

- macOS 27 or later on Apple Silicon.
- Cities: Skylines 1 installed through Steam.
- Skyve's **Companion mod**, Workshop package 2881031511, subscribed in the game. The app relies on it and never ships a mod of its own.
- To build it: Xcode 27 with the macOS 27 SDK. The first build fetches Sparkle from GitHub through Swift Package Manager.

## Working alongside Skyve

The app keeps to Skyve's own files and formats, so Wine Skyve keeps working on the same data:
- the playset files and `CurrentPlayset` in the **Skyve folder**;
- `ModConfig.xml`, `AssetConfig.xml` and `DlcConfig.xml`;
- `SubscriptionTransfer.xml`;
- the **Enabled** flags in `userGameState.cgs`.

These rules keep the two from getting in each other's way:
- **Single writer.** While a `Skyve.exe` process is running, the app writes nothing and stays in **Read-only mode**.
- **Pending apply.** An **Apply** made while the game or Skyve is running is held until both have quit.
- **Byte compatibility.** A file it doesn't change keeps its bytes and its modification date. A file it changes comes out exactly as Skyve would write it.
- **The bottle stays Skyve's.** The app never writes into a CrossOver bottle. If Wine Skyve's own copy of the current playset disagrees with the shared file, the app shows a notice.

`docs/DECISIONS.md` has the full design, and `docs/adr/` the decisions behind it.

## Building

The project has two parts:
- the `skyve-macos.xcodeproj` app, in SwiftUI;
- the `SkyveCore/` Swift package, which holds all the domain logic and has no dependencies.

The app's one third-party dependency is Sparkle, for updates.

- **Xcode.** Open `skyve-macos.xcodeproj` and run the `skyve-macos` scheme. Debug builds sign with Apple Development under the personal team, and use the bundle id `com.thedevdavid.skyve-macos.debug`.
- **Command line.** `tools/build-app.sh` builds the Debug app unsigned and prints its path.
- **Tests and checks.** `tools/check.sh` builds the package, runs every test against the committed fixtures, and builds the app. Run it before every commit.
- **Screenshots.** `tools/screenshots.sh` writes a PNG of every sidebar section, drawn from the fixtures.

`AGENTS.md` describes the layout and the rules for working in the code.

## Releasing

Releases are Developer ID-signed and notarized, with the Hardened Runtime and no sandbox. They're shipped outside the Mac App Store and update through Sparkle. `tools/release.sh` builds a release, and `tools/release.sh --dry-run` runs as much of it as it can without a certificate. `docs/RELEASING.md` has the one-time setup and the release steps.
