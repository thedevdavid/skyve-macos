import Foundation

extension Core {
    /// Skyve's OverrideGameChanges: after the game changed the **Enabled** flags in
    /// `userGameState.cgs`, such as in its Content Manager, writes back the flags an **Apply** of
    /// the **Current playset** gives, so the playset stays what the game loads. Only
    /// `userGameState.cgs` is written, and only when a flag differs; `ModConfig.xml`, the other
    /// files and the playset's `LastUsed` stay as they are.
    ///
    /// It writes nothing while a **Troubleshooting session** is active, since its round differs
    /// from the playset on purpose, while a **Pending apply** waits, which writes the flags itself
    /// when it runs, or when `userGameState.cgs` can't be read. Like every write, it is refused in
    /// **Read-only mode** and while Skyve.exe or the game runs. Returns whether it wrote.
    @discardableResult
    public func overrideGameChanges() async throws(WriteFailure) -> Bool {
        try await writeGate.serialWrites.run {
            await Result { () async throws(WriteFailure) in try await overrideGameChangesNow() }
        }.get()
    }

    private func overrideGameChangesNow() async throws(WriteFailure) -> Bool {
        guard troubleshootingSession() == nil, pendingApply() == nil,
              let current = PlaysetsReader.currentPlaysetName(in: roots),
              let preview = await applyPreview(ofPlaysetNamed: current),
              !preview.unreadableFiles.contains(where: { $0.file == .userGameState }),
              let flags = preview.file(.gameSide(.userGameState)), flags.write != .unchanged
        else { return false }
        let file = roots.gameData.appending(path: flags.file.relativePath)
        try await writeGate.write([PlannedWrite(file: file, write: flags.write)], probe: processProbe, whileGameRuns: false)
        return true
    }
}
