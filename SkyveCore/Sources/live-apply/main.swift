// The live apply test of the gate in docs/DECISIONS.md: applies one playset to this Mac's live
// folders with writes allowed. A Debug-only tool for that one test, never part of the app.
#if DEBUG
import CryptoKit
import FixtureSupport
import Foundation
import SkyveCore

let usage = """
    Usage: swift run --package-path SkyveCore live-apply --playset <name> [--write]
                                                       [--fixture-layout <folder>]

    Applies one playset to this Mac's live Game data folder, with writes allowed and the real
    process probe, exactly as the app's Apply does. Without --write it only prints the Apply
    preview. It refuses while Skyve.exe or the game runs, and keeps no Pending apply.
    It prints every file it rewrote, with its SHA-256 before and after, and each change.

      --playset <name>           The playset to apply.
      --write                    Write. Without it, nothing is written.
      --fixture-layout <folder>  Apply to a folder in the fixture layout, such as a copy of
                                 SkyveCore/Fixtures, instead of the live folders.
    """

func exitWithUsage() -> Never {
    print(usage)
    exit(2)
}

var playsetName: String?
var writes = false
var layout: URL?
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    switch argument {
    case "--playset":
        guard let value = arguments.popFirst(), !value.isEmpty else { exitWithUsage() }
        playsetName = value
    case "--write": writes = true
    case "--fixture-layout":
        guard let value = arguments.popFirst() else { exitWithUsage() }
        layout = URL(filePath: value, directoryHint: .isDirectory)
    case "--help":
        print(usage)
        exit(0)
    default: exitWithUsage()
    }
}
guard let playsetName else { exitWithUsage() }

var roots = layout.map { FixtureLayout.roots(in: $0) } ?? Roots.discover(home: FileManager.default.homeDirectoryForCurrentUser, overrides: FolderOverrides())
// A temporary app storage, so the run can't leave a Pending apply for the app.
let storage = FileManager.default.temporaryDirectory.appending(path: "skyve-live-apply-\(UUID().uuidString)", directoryHint: .isDirectory)
roots.appStorage = storage

/// Removes the temporary app storage, then exits.
func finish(_ status: Int32) -> Never {
    try? FileManager.default.removeItem(at: storage)
    exit(status)
}
let probe = SystemProcessProbe()
let core = Core.open(roots: roots, processProbe: probe, writePolicy: writes ? .allowing : .refusing)

print("Game data folder: \(roots.gameData.path(percentEncoded: false))")
let running = await probe.runningProcesses()
if running.isSkyveRunning || running.isGameRunning {
    print("Refused: \(running.isSkyveRunning ? "Skyve.exe" : "the game") is running. Nothing was written.")
    finish(1)
}
guard let preview = await core.applyPreview(ofPlaysetNamed: playsetName) else {
    print("There is no playset named \(playsetName).")
    finish(1)
}

func hash(_ url: URL) -> String {
    guard let data = FileManager.default.contents(atPath: url.path(percentEncoded: false)) else { return "(none)" }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

// Every playset file too, since the apply re-saves the playset with its LastUsed.
let profiles = roots.gameData.appending(path: "Skyve/Profiles", directoryHint: .isDirectory)
let playsetFiles = ((try? FileManager.default.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
let watched = preview.files.map { roots.gameData.appending(path: $0.file.relativePath) } + playsetFiles
let before = Dictionary(uniqueKeysWithValues: watched.map { ($0, hash($0)) })

print(writes ? "Applying \(preview.playsetName):" : "Apply preview of \(preview.playsetName) (nothing is written without --write):")
for file in preview.files {
    print("  \(file.file.relativePath): \(file.write == .unchanged ? "unchanged" : "rewritten"), \(file.changes.count) changes")
    for change in file.changes { print("      \(change)") }
}
if !preview.forcedRequiredMods.isEmpty { print("  Required mods forced on: \(preview.forcedRequiredMods)") }
if !preview.missingMods.isEmpty || !preview.missingAssets.isEmpty {
    print("  Missing, so not applied: \(preview.missingMods.count) mods, \(preview.missingAssets.count) assets")
}
if !preview.unreadableFiles.isEmpty { print("  Not previewed: \(preview.unreadableFiles)") }
guard writes else { finish(0) }

do {
    switch try await core.apply(playsetNamed: playsetName) {
    case .pending:
        print("The game or Skyve.exe started during the apply, before any file was replaced. Nothing was written.")
        finish(1)
    case .applied:
        print("Written:")
        var wrote = false
        for url in watched where hash(url) != before[url] {
            wrote = true
            print("  \(url.path(percentEncoded: false))")
            print("      sha256 \(before[url] ?? "(none)") -> \(hash(url))")
        }
        if !wrote { print("  nothing: every file already held these bytes") }
    }
} catch {
    print("Refused or failed: \(error.message). Every original file is intact unless a path is listed above.")
    finish(1)
}
finish(0)
#else
print("live-apply is a Debug-only tool.")
#endif
