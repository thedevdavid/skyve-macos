import Foundation

extension Core {
    /// Excludes the DLCs `ids`, or includes them again, as Skyve's DLC list does: `DlcConfig.xml`'s
    /// removed list loses or gains each id, a new one added at the end, and the file keeps its
    /// line endings and the game's available and owned lists. The **Current playset**'s
    /// excluded DLCs change the same way in the same write, as Skyve's next automatic save of
    /// it would gather them, so applying it again keeps the change.
    ///
    /// Nothing is rewritten when nothing would change. It is refused in **Read-only mode** and,
    /// since the **Companion mod** rewrites `DlcConfig.xml` as the game starts and reads the
    /// removed list only then, while the game runs (``WriteFailure/gameRunning``). Returns the
    /// write of `DlcConfig.xml`.
    @discardableResult
    public func setDLCsExcluded(_ ids: [UInt32], _ excluded: Bool) async throws(WriteFailure) -> FileWrite {
        try await writeGate.authorizeWrite(probe: processProbe, whileGameRuns: false)
        return try await writeGate.serialWrites.run {
            await Result { () async throws(WriteFailure) -> FileWrite in
                let configFile = roots.gameData.appending(path: GameSideFile.dlcConfig.relativePath)
                let existing = FileManager.default.contents(atPath: configFile.path(percentEncoded: false))
                let before = existing.flatMap { try? DlcConfig(document: $0) }
                var config = before ?? DlcConfig()
                if excluded {
                    for id in ids where !config.removedDLCs.contains(id) { config.removedDLCs.append(id) }
                } else {
                    config.removedDLCs.removeAll { ids.contains($0) }
                }
                let configWrite: FileWrite = config.removedDLCs == (before?.removedDLCs ?? [])
                    ? .unchanged
                    : FileWrite(existing: existing, new: config.document)
                var writes = [PlannedWrite(file: configFile, write: configWrite)]
                if let playset = currentPlaysetDLCWrite(ids, excluded) { writes.append(playset) }
                try await writeGate.write(writes, probe: processProbe, whileGameRuns: false)
                return configWrite
            }
        }.get()
    }

    /// The **Current playset**'s save with `ids` excluded or included, or `nil` when there is
    /// no Current playset or its file can't be read.
    private func currentPlaysetDLCWrite(_ ids: [UInt32], _ excluded: Bool) -> PlannedWrite? {
        guard let name = PlaysetsReader.currentPlaysetName(in: roots),
              let file = PlaysetsReader.playsetFile(named: name, in: roots),
              let existing = FileManager.default.contents(atPath: file.path(percentEncoded: false)),
              let json = try? NewtonsoftJSON(parsing: existing)
        else { return nil }
        let original = PlaysetDocument(json: json)
        var document = original
        for id in ids { document.setDLC(id, excluded: excluded) }
        return PlannedWrite(file: file, write: document == original ? .unchanged : FileWrite(existing: existing, new: document.bytes))
    }
}
