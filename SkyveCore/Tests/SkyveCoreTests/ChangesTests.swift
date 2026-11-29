import Foundation
import SkyveCore
import Testing

@Suite("Change notifications")
struct ChangesTests {
    let temporary: TemporaryRoots
    let core: Core

    init() throws {
        temporary = try TemporaryRoots()
        core = Core.open(roots: temporary.roots, processProbe: FakeProcessProbe())
    }

    /// Writes `path` after the stream is listening and waits for a batch containing `change`.
    private func batch(after path: String, containing change: Change) async throws -> Set<Change>? {
        try await firstElement(of: core.changes(), touching: { try temporary.write("changed", to: path) }) { $0.contains(change) }
    }

    @Test("a change to each watched file is reported as its kind of change", arguments: [
        ("GameData/Skyve/Profiles/Default.json", Change.skyveFile("Profiles/Default.json")),
        ("GameData/userGameState.cgs", .gameState),
        ("GameData/Addons/Mods/LocalMod/LocalMod.dll", .localMod("LocalMod")),
        ("GameData/Addons/Assets/LocalAsset/Building.crp", .localAsset("LocalAsset")),
        ("Steam/steamapps/workshop/appworkshop_255710.acf", .workshopRecord),
    ])
    func reportsEachKind(path: String, change: Change) async throws {
        #expect(try await batch(after: path, containing: change) != nil)
    }

    @Test("a Workshop update is reported as its Workshop id")
    func workshopPackage() async throws {
        let path = "Steam/steamapps/workshop/content/255710/1111111111/Mod.dll"
        let batch = try await settledBatch(after: path, containing: .workshopPackage(1_111_111_111))
        #expect(batch?.contains(.workshopPackage(2_222_222_222)) == false)
    }

    /// Like `batch(after:containing:)`, for tests that assert an absence. FSEvents can still
    /// deliver the folder creations made by `TemporaryRoots` after the stream starts, so this
    /// counts only batches after the first one that reports the rewritten Workshop record.
    /// Events arrive in order, so every earlier event has drained by then.
    private func settledBatch(after path: String, containing change: Change) async throws -> Set<Change>? {
        let changes = core.changes()
        let file = temporary.folder.appending(path: path)
        let record = temporary.folder.appending(path: "Steam/steamapps/workshop/appworkshop_255710.acf")
        return await withTaskGroup(of: Set<Change>?.self) { group in
            group.addTask {
                var settled = false
                for await batch in changes {
                    if !settled {
                        settled = batch.contains(.workshopRecord)
                    } else if batch.contains(change) {
                        return batch
                    }
                }
                return nil
            }
            // Both rewritten until the group ends, since the stream starts listening late
            // while the suite runs. Only a batch after the first settled one counts.
            group.addTask {
                while !Task.isCancelled {
                    try? Data("settle".utf8).write(to: record)
                    try? Data("changed".utf8).write(to: file)
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(30))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    @Test("a Cupertino report written for the first time is reported")
    func cupertinoReport() async throws {
        let found = try await firstElement(of: core.changes(), touching: {
            try FileManager.default.createDirectory(
                at: temporary.folder.appending(path: "GameData/Cupertino", directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )
            try temporary.write("{}", to: "GameData/Cupertino/report.json")
        }) { $0.contains(.cupertino) }
        #expect(found != nil)
    }

    @Test("a Workshop item reached through a doubled separator, 255710//<id>, resolves to the same id")
    func doubledSeparator() async throws {
        var roots = temporary.roots
        roots.workshop = URL(filePath: temporary.folder.path(percentEncoded: false) + "/Steam/steamapps/workshop/content/255710//")
        let core = Core.open(roots: roots, processProbe: FakeProcessProbe())
        let found = try await firstElement(of: core.changes(), touching: {
            try temporary.write("changed", to: "Steam/steamapps/workshop/content/255710/2222222222/Mod.dll")
        }) { $0.contains(.workshopPackage(2_222_222_222)) }
        #expect(found != nil)
    }
}
