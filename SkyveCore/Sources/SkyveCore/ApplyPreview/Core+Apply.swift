import Foundation

/// What ``Core/apply(playsetNamed:now:timeZone:)`` did.
public enum ApplyOutcome: Sendable, Equatable {
    /// The **Game-side files** now hold exactly this preview's bytes. Files it marks
    /// ``FileWrite/unchanged`` weren't touched. An apply the player asked for also re-saved the
    /// playset with its `LastUsed`, which the preview doesn't list.
    case applied(ApplyPreview)
    /// The game or Skyve.exe was running, so the apply was recorded as a **Pending apply** and
    /// nothing game-side was written.
    case pending(PendingApply)
}

/// Why ``Core/apply(playsetNamed:now:timeZone:)`` applied nothing, or stopped part way.
public enum ApplyFailure: Error, Sendable, Equatable {
    /// The **Write gate** refused, or a file couldn't be written.
    case write(WriteFailure)
    /// There is no playset with this name.
    case noSuchPlayset(String)
    /// The game or Skyve.exe is running and the **Pending apply** couldn't be recorded.
    case pendingApplyNotRecorded(reason: String)

    public var message: String {
        switch self {
        case .write(let failure): failure.message
        case .noSuchPlayset(let name): "There is no playset named \(name)"
        case .pendingApplyNotRecorded(let reason): "Couldn't keep the apply for later: \(reason)"
        }
    }
}

extension Core {
    /// Applies the playset with this name, compared ignoring case as Skyve does, to the
    /// **Game-side files** and `CurrentPlayset`.
    ///
    /// It writes exactly what ``applyPreview(ofPlaysetNamed:)`` shows, computed by the same
    /// code at the moment of the apply: each rewritten file atomically, and no unchanged file
    /// at all. While the game or Skyve.exe runs it records a **Pending apply** instead, which
    /// replaces any earlier one; a direct apply clears it. A game that starts during the apply,
    /// before any file is replaced, makes it a **Pending apply** too. Applies run one at a time.
    /// With the refusing ``WritePolicy``, which the app always has, it refuses and records
    /// nothing.
    ///
    /// An apply that rewrites anything also saves the playset with `LastUsed` set to `now`, as
    /// Skyve does, in the same atomic write: in `timeZone`'s offset, to the microsecond, as Wine
    /// Skyve writes it. An apply that changes nothing leaves the playset alone too.
    public func apply(playsetNamed name: String, now: Date = .now, timeZone: TimeZone = .current) async throws(ApplyFailure) -> ApplyOutcome {
        try await apply(playsetNamed: name, leavingOut: [], stampingLastUsedIn: timeZone, now: now)
    }

    /// Applies the playset with the entries of some installed mods and assets left out, and
    /// entries for others added, named by their game paths, as a **Troubleshooting session**
    /// round does. The playset file is
    /// touched only with `stampingLastUsedIn`, for an apply the player asked for: Skyve's
    /// automatic saves after an edit don't set `LastUsed`.
    func apply(playsetNamed name: String, leavingOut leftOut: Set<String>, addingIn added: Set<String> = [], stampingLastUsedIn timeZone: TimeZone? = nil, now: Date = .now) async throws(ApplyFailure) -> ApplyOutcome {
        // One apply at a time, so the Apply button and a pending apply running never mix.
        try await writeGate.serialWrites.run {
            await Result { () async throws(ApplyFailure) in try await applyNow(playsetNamed: name, leavingOut: leftOut, addingIn: added, stampingLastUsedIn: timeZone, now: now) }
        }.get()
    }

    /// The apply itself, for a caller already inside ``WriteGate/serialWrites``. Its outcome
    /// goes in the app's own log.
    func applyNow(playsetNamed name: String, leavingOut leftOut: Set<String>, addingIn added: Set<String> = [], stampingLastUsedIn timeZone: TimeZone? = nil, now: Date) async throws(ApplyFailure) -> ApplyOutcome {
        let result = await Result { () async throws(ApplyFailure) in
            try await applyUnrecorded(playsetNamed: name, leavingOut: leftOut, addingIn: added, stampingLastUsedIn: timeZone, now: now)
        }
        recordApply(of: name, result, at: now)
        return try result.get()
    }

    private func applyUnrecorded(playsetNamed name: String, leavingOut leftOut: Set<String>, addingIn added: Set<String>, stampingLastUsedIn timeZone: TimeZone?, now: Date) async throws(ApplyFailure) -> ApplyOutcome {
        let processes = await processProbe.runningProcesses()
        // In Read-only mode an apply is refused, never recorded as a pending apply.
        if !writeGate.allowsWrites, let reason = writeGate.readOnlyReason(while: processes) {
            throw .write(.refused(reason))
        }
        guard let preview = await applyPreview(ofPlaysetNamed: name, leavingOut: leftOut, addingIn: added) else { throw .noSuchPlayset(name) }
        let store = PendingApplyStore(storage: roots.appStorage)
        let pending = PendingApply(playsetName: preview.playsetName, recordedAt: now, leftOutGamePaths: leftOut.sorted(), addedGamePaths: added.sorted())

        if processes.isGameRunning || processes.isSkyveRunning {
            return try recordPending(pending, in: store)
        }
        var writes = preview.files.map { PlannedWrite(file: roots.gameData.appending(path: $0.file.relativePath), write: $0.write) }
        if let timeZone, !preview.changesNothing, let stamp = lastUsedWrite(ofPlaysetNamed: preview.playsetName, at: now, in: timeZone) {
            writes.append(stamp)
        }
        do {
            try await writeGate.write(writes, probe: processProbe, whileGameRuns: false)
        } catch .gameRunning {
            // The game started during the apply, before any file was replaced.
            return try recordPending(pending, in: store)
        } catch {
            throw .write(error)
        }
        // An earlier pending apply would undo this one once it ran.
        if store.read() != nil, (try? store.clear(gate: writeGate)) != nil {
            writeGate.pendingApplyRecordChanges.notify()
        }
        return .applied(preview)
    }

    /// Clears the record if it is still `pending`, in a turn of its own: a playset rename may
    /// have moved it to the new name since, and that record stays. Returns whether it cleared.
    private func clear(_ pending: PendingApply, in store: PendingApplyStore) async -> Bool {
        await writeGate.serialWrites.run {
            guard store.read() == pending else { return false }
            return (try? store.clear(gate: writeGate)) != nil
        }
    }

    private func recordPending(_ pending: PendingApply, in store: PendingApplyStore) throws(ApplyFailure) -> ApplyOutcome {
        do {
            try store.record(pending, gate: writeGate)
        } catch {
            throw .pendingApplyNotRecorded(reason: roots.appStorage == nil ? "there is no app storage folder" : error.localizedDescription)
        }
        writeGate.pendingApplyRecordChanges.notify()
        return .pending(pending)
    }

    /// The **Pending apply** recorded now, or `nil` when there is none.
    public func pendingApply() -> PendingApply? {
        PendingApplyStore(storage: roots.appStorage).read()
    }

    /// Yields the **Pending apply** status, then each change to it, and runs the recorded apply
    /// as soon as the game and Skyve.exe have both quit. When they aren't running when the
    /// stream starts, which is when the app starts, a recorded apply runs right away.
    ///
    /// The app keeps one such stream and turns ``PendingApplyUpdate/applied(_:_:)`` into a
    /// notification.
    public func pendingApplyUpdates() -> AsyncStream<PendingApplyUpdate> {
        enum Trigger { case processes(RunningProcesses), recordChanged }
        let (triggers, trigger) = AsyncStream.makeStream(of: Trigger.self)
        // Both subscribe now, so nothing that changes before the tasks start is missed.
        let recordChanges = writeGate.pendingApplyRecordChanges.stream()
        let coexistence = coexistenceUpdates()
        let feeding = Task {
            await withDiscardingTaskGroup { group in
                group.addTask { for await state in coexistence { trigger.yield(.processes(state.processes)) } }
                group.addTask { for await _ in recordChanges { trigger.yield(.recordChanged) } }
            }
            trigger.finish()
        }

        let (stream, continuation) = AsyncStream.makeStream(of: PendingApplyUpdate.self)
        let running = Task {
            let store = PendingApplyStore(storage: roots.appStorage)
            var status = store.read()
            continuation.yield(.status(status))
            var processes: RunningProcesses?
            for await event in triggers {
                if case .processes(let running) = event { processes = running }
                let pending = store.read()
                if pending != status {
                    status = pending
                    continuation.yield(.status(pending))
                }
                guard let pending, let processes, !processes.isGameRunning, !processes.isSkyveRunning else { continue }
                do throws(ApplyFailure) {
                    if case .applied(let preview) = try await apply(playsetNamed: pending.playsetName, leavingOut: Set(pending.leftOutGamePaths), addingIn: Set(pending.addedGamePaths)) {
                        continuation.yield(.applied(pending, preview))
                    }
                } catch {
                    if case .noSuchPlayset = error, await clear(pending, in: store) {
                        writeGate.pendingApplyRecordChanges.notify()
                    }
                    continuation.yield(.failed(pending, reason: error.message))
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in
            feeding.cancel()
            running.cancel()
        }
        return stream
    }
}
