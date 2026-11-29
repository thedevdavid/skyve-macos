# Reuse Skyve's companion mod and shared files

skyve-macos drives the game only through the files Skyve's in-game companion mod (Workshop item 2881031511) already reads, in the game data folder's `Skyve/` subfolder plus `userGameState.cgs`. It never ships a Workshop item or a mod of its own. A second companion mod would patch the same game loading and Steam code, clash with Skyve's "only one Skyve" checks, and redistribute code from an unlicensed repo. A separate data folder is impossible, because the companion mod hard-codes `Skyve/`.

## Consequences

- Both apps share one set of files with no lock between them. This app goes read-only before every write while a `Skyve.exe` process runs. Wine Skyve keeps `ModConfig.xml`, `AssetConfig.xml` and `DlcConfig.xml` in memory without watching them, so its next save would undo our edits.
- Written files must match Skyve's output exactly: the same path strings (the `.enabled` keys hash the folder path), CRLF line endings, no byte-order mark and no trailing newline. A file whose content would not change is never rewritten.
- Subscribing goes through the companion mod's queue file, which it processes at the next game start. No `steam://` route subscribes or unsubscribes.
