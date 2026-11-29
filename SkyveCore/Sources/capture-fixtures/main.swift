import FixtureSupport
import Foundation
import SkyveCore

let usage = """
    Usage: swift run capture-fixtures [--out <folder>] [--workshop-id <id>]...
                                      [--keep-entry <file>=<text>]... [--placeholders]
                                      [--bottle <name>] [--steam-details <id>]...
                                      [--snapshot <folder>]

    Copies real files from this Mac's live folders into a new folder, in the layout of
    SkyveCore/Fixtures/, with the home path rewritten to /Users/fixture and Steam ids
    replaced. Live files are only read.

      --workshop-id <id>         Copy this Workshop item. The Workshop record and the Skyve
                                 folder's files keep only the entries of these items, and of
                                 the game mods and local mods.
      --keep-entry <file>=<text> Also keep every entry of <file> that contains <text>. <file> is
                                 one of: \(TrimmedFile.allCases.map(\.rawValue).joined(separator: ", ")).
      --placeholders             Replace every file in a package with a placeholder, keeping
                                 its name.
      --bottle <name>            Copy Wine Skyve's settings from this CrossOver bottle only,
                                 under the bottle name \(FixtureCapture.bottleName).
      --steam-details <id>       Also record Steam's public item details for this id, cut to
                                 the fields the core reads, into \(SteamDetailsRecording.path).
                                 The one network request: Steam's keyless Web API.

      --snapshot <folder>        Take the Game data files and the Workshop record from this
                                 snapshot of a Wine Skyve run (GameData/ and
                                 appworkshop_255710.acf) instead of the live folders, with
                                 SubscriptionTransfer.xml, LoadingScreenModRevisited.xml and
                                 the Load Order Mod playsets in LoadOrder/LOMPlaysets/.
                                 Packages still come from the live folders.

    Review the output before copying anything into SkyveCore/Fixtures/.
    tools/capture-fixtures.sh runs this with the fixtures' own item set.
    """

var output = FileManager.default.temporaryDirectory
    .appending(path: "skyve-fixtures-\(UUID().uuidString)", directoryHint: .isDirectory)
var workshopIDs: Set<String> = []
var keptEntries: [KeptEntry] = []
var placeholders = false
var bottle: String?
var steamDetailIDs: [WorkshopID] = []
var snapshot: URL?

func exitWithUsage() -> Never {
    print(usage)
    exit(2)
}

var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    switch argument {
    case "--out":
        guard let value = arguments.popFirst() else { exitWithUsage() }
        output = URL(filePath: value, directoryHint: .isDirectory)
    case "--workshop-id":
        guard let value = arguments.popFirst(), !value.isEmpty, value.allSatisfy(\.isNumber) else { exitWithUsage() }
        workshopIDs.insert(value)
    case "--keep-entry":
        guard let value = arguments.popFirst(), let entry = KeptEntry(argument: value) else { exitWithUsage() }
        keptEntries.append(entry)
    case "--placeholders":
        placeholders = true
    case "--bottle":
        guard let value = arguments.popFirst(), !value.isEmpty else { exitWithUsage() }
        bottle = value
    case "--steam-details":
        guard let value = arguments.popFirst(), let id = UInt64(value) else { exitWithUsage() }
        steamDetailIDs.append(WorkshopID(id))
    case "--snapshot":
        guard let value = arguments.popFirst(), !value.isEmpty else { exitWithUsage() }
        snapshot = URL(filePath: value, directoryHint: .isDirectory)
    case "--help":
        print(usage)
        exit(0)
    default:
        exitWithUsage()
    }
}

let home = FileManager.default.homeDirectoryForCurrentUser
let capture = FixtureCapture(live: .standardLocations(home: home), homePath: home.path(percentEncoded: false))
let request = CaptureRequest(items: ItemSet(workshopIDs: workshopIDs, keptEntries: keptEntries), placeholders: placeholders, bottle: bottle, snapshot: snapshot)

do {
    let report = try capture.capture(into: output, request: request)
    if !steamDetailIDs.isEmpty {
        try await SteamDetailsRecording.record(ids: steamDetailIDs, into: output)
        print("Recorded \(SteamDetailsRecording.path)")
    }
    print("Captured into \(output.path(percentEncoded: false))")
    print("  copied   \(report.copied.count) files")
    report.missing.forEach { print("  missing  \($0)") }
    report.untrimmed.forEach { print("  WHOLE    \($0): no entry the trim knows; copied untrimmed") }
    report.pending.forEach { print("  pending  \($0.file): \($0.reason)") }
    report.unmatchedEnabledKeys.forEach { print("  no mod   userGameState.cgs key \($0) matches no mod folder; left out") }
    report.leaks.forEach { print("  LEAK     \($0)") }
    exit(report.leaks.isEmpty ? 0 : 1)
} catch {
    print("Capture refused: \(error)")
    exit(1)
}
