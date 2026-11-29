import Foundation

/// What a **Troubleshooting session** halves.
public enum TroubleshootingKind: String, Sendable, Codable, CaseIterable {
    /// The **Current playset**'s **Included** **Mods**, except the **Required mods**.
    case mods
    /// The **Current playset**'s **Included** **Assets**.
    case assets
}

/// What the player thinks is wrong, which decides what a **Troubleshooting session** halves,
/// as Skyve's three troubleshooting choices do.
public enum TroubleshootingCause: String, Sendable, Codable, CaseIterable {
    /// An **Included** item causes a problem. Each round leaves half of the suspects out.
    case includedItem
    /// An **Included** item installed or updated in the last 7 days causes a problem: only
    /// those are suspects. Each round leaves half of them out.
    case recentItem
    /// The game lacks an item the playset leaves out, such as one another playset uses. Each
    /// round adds half of the suspects to the playset.
    case leftOutItem

    /// Whether a round adds suspects to the playset, rather than leaving them out.
    public var addsSuspects: Bool { self == .leftOutItem }

    /// Whether the player's answer, the problem still there or the item still lacking, puts
    /// the item at fault among the suspects the round tested.
    func faultIsAmongTested(problemStillThere: Bool) -> Bool {
        problemStillThere != addsSuspects
    }
}

/// Where a **Troubleshooting session**'s round is, as Skyve's troubleshooting follows the
/// game: it waits for the game to start with the round, then to quit, then for the answer.
/// It is a hint only: the player can answer at any stage.
public enum TroubleshootingStage: String, Sendable, Codable {
    case waitingForLaunch
    case waitingForQuit
    case waitingForAnswer
}

/// What ``Core/followTroubleshootingGame()`` found.
public struct TroubleshootingFollowing: Sendable, Equatable {
    public var session: TroubleshootingSession
    /// This call saw the game quit after playing the round, so the round now waits for the
    /// answer: the app asks for it, as Skyve does.
    public var asksForAnswer: Bool
}

/// How a **Troubleshooting session** ends.
public enum TroubleshootingEnd: Sendable, Equatable {
    /// The playset is applied as it is again.
    case restore
    /// The playset is edited to what the round applies, so the game keeps loading it, as
    /// Skyve keeps the current configuration.
    case keepRound
}

/// One playset entry a **Troubleshooting session** can leave out or add.
public struct TroubleshootingItem: Sendable, Hashable, Codable {
    /// The entry's path as the playset stores it, or would store it, with Skyve's path token.
    public var relativePath: String
    public var name: String
    /// The installed **Mod**'s or **Asset**'s path as the game builds it.
    public var gamePath: String
}

/// A **Troubleshooting session**, as kept in the app's storage.
public struct TroubleshootingSession: Sendable, Equatable, Codable {
    /// The **Playset** whose items are halved. Each round is an **Apply** of it with some
    /// entries left out; the playset file itself never changes.
    public var playsetName: String
    public var kind: TroubleshootingKind
    public var cause: TroubleshootingCause
    public var startedAt: Date
    /// The round now applied, from 1. 0 when the session found its item before any round.
    public var round: Int
    /// Where the round is, as the game starts and quits.
    public var stage: TroubleshootingStage
    /// The most rounds the session can take, from its start.
    public var totalRounds: Int
    /// The items one of which is at fault. Mods that need each other are one group, so they
    /// are kept or left out together.
    public var suspects: [[TroubleshootingItem]]
    /// The suspects this round tests: the ones it keeps, or for ``TroubleshootingCause/leftOutItem``
    /// the ones it adds.
    public var underTest: [[TroubleshootingItem]]
    /// The entries this round leaves out of the playset.
    public var leftOut: [TroubleshootingItem]
    /// The entries this round adds to the playset.
    public var added: [TroubleshootingItem]
    /// The item at fault, or the mods that need each other at fault together, once the session
    /// has narrowed it down. Its last round then applies the playset without it, or for
    /// ``TroubleshootingCause/leftOutItem`` with it added, as Skyve keeps it, until the session
    /// stops.
    public var found: [TroubleshootingItem]?

    public var isFinished: Bool { found != nil }

    /// The game paths of the entries this round leaves out.
    var leftOutGamePaths: Set<String> { Set(leftOut.map(\.gamePath)) }
    /// The game paths of the entries this round adds.
    var addedGamePaths: Set<String> { Set(added.map(\.gamePath)) }
}

/// What a **Troubleshooting session** would test, before it starts.
public struct TroubleshootingPlan: Sendable, Equatable {
    public var playsetName: String
    public var kind: TroubleshootingKind
    public var cause: TroubleshootingCause
    public var suspects: [[TroubleshootingItem]]
    /// The most rounds halving the suspects can take.
    public var totalRounds: Int
}

/// A session after a start or an answer, with what applying its round did.
public struct TroubleshootingStep: Sendable, Equatable {
    public var session: TroubleshootingSession
    /// The **Apply** of the round, the last one applying the session's finding. With the closed
    /// write gate it is the gate's refusal; the round's **Apply preview** still shows what it
    /// would write.
    public var apply: Result<ApplyOutcome, ApplyFailure>
}

public enum TroubleshootingFailure: Error, Sendable, Equatable {
    /// There is no **Current playset** to halve.
    case noCurrentPlayset
    /// The **Current playset** has nothing of that kind to test.
    case nothingToTest
    /// A session is already running; stop it first.
    case alreadyRunning
    /// No session is running.
    case noSession
    /// The session has already found its item; stop it to restore the playset.
    case alreadyFound
    /// The session couldn't be kept in the app's storage.
    case notSaved(reason: String)
    /// The playset couldn't be applied again, so the session keeps running.
    case restore(ApplyFailure)
    /// The playset couldn't be edited to keep the round, so the session keeps running.
    case keepRound(PlaysetEditFailure)

    public var message: String {
        switch self {
        case .noCurrentPlayset: "There is no current playset to troubleshoot"
        case .nothingToTest: "The current playset has nothing of that kind to test"
        case .alreadyRunning: "A troubleshooting session is already running"
        case .noSession: "No troubleshooting session is running"
        case .alreadyFound: "The session has already found the item at fault"
        case .notSaved(let reason): "Couldn't keep the troubleshooting session: \(reason)"
        case .restore(let failure): "Couldn't restore the playset: \(failure.message)"
        case .keepRound(let failure): "Couldn't keep the round in the playset: \(failure.message)"
        }
    }
}

extension Core {
    /// The **Troubleshooting session** kept in the app's storage, or `nil` when none runs.
    public func troubleshootingSession() -> TroubleshootingSession? {
        TroubleshootingStore(storage: roots.appStorage).read()
    }

    /// What a session of this kind would halve in the **Current playset**. It writes nothing.
    /// For ``TroubleshootingCause/recentItem``, recent means changed since midnight seven days
    /// before `now` in `calendar`, as Skyve counts it.
    public func troubleshootingPlan(
        _ kind: TroubleshootingKind, cause: TroubleshootingCause = .includedItem, now: Date = .now, calendar: Calendar = .current
    ) async throws(TroubleshootingFailure) -> TroubleshootingPlan {
        let files = GameSideFiles(gameData: roots.gameData)
        let library = LibraryScan(roots: roots).library().joined(with: files)
        let playsets = PlaysetsReader(roots: roots, library: LibraryIndex(library)).read()
        guard let playset = playsets.current else { throw .noCurrentPlayset }
        let requirements = ModRequirements(data: CompatibilityStore(storage: roots.appStorage).snapshotData())
        let since = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)) ?? now
        let suspects = SuspectHalving.suspects(
            kind, cause: cause, in: playset, library: library, game: PathTokens(roots.seenByGame), requirements: requirements, recentSince: since)
        return TroubleshootingPlan(playsetName: playset.name, kind: kind, cause: cause, suspects: suspects, totalRounds: SuspectHalving.mostRounds(suspects))
    }

    /// Starts a session over the **Current playset** and applies its first round, which keeps
    /// half of the suspects and leaves the other half out, or for
    /// ``TroubleshootingCause/leftOutItem`` adds half of them.
    public func startTroubleshooting(
        _ kind: TroubleshootingKind, cause: TroubleshootingCause = .includedItem, now: Date = .now, calendar: Calendar = .current
    ) async throws(TroubleshootingFailure) -> TroubleshootingStep {
        try await serially { () async throws(TroubleshootingFailure) in
            let store = TroubleshootingStore(storage: roots.appStorage)
            guard store.read() == nil else { throw .alreadyRunning }
            let plan = try await troubleshootingPlan(kind, cause: cause, now: now, calendar: calendar)
            guard !plan.suspects.isEmpty else { throw .nothingToTest }
            var session = TroubleshootingSession(
                playsetName: plan.playsetName, kind: kind, cause: cause, startedAt: now, round: 0, stage: .waitingForLaunch, totalRounds: plan.totalRounds,
                suspects: plan.suspects, underTest: [], leftOut: [], added: [], found: nil
            )
            SuspectHalving.nextRound(&session, from: plan.suspects)
            return try await saveAndApply(session, in: store, now: now)
        }
    }

    /// Narrows the session by the player's answer: the problem is still there with this round's
    /// selection, or it is gone. For ``TroubleshootingCause/leftOutItem`` the problem is the
    /// item still lacking, so it is among the suspects the round didn't add. Then applies the
    /// next round, unless that answer found the item.
    public func answerTroubleshooting(problemStillThere: Bool, now: Date = .now) async throws(TroubleshootingFailure) -> TroubleshootingStep {
        try await serially { () async throws(TroubleshootingFailure) in
            let store = TroubleshootingStore(storage: roots.appStorage)
            guard var session = store.read() else { throw .noSession }
            guard !session.isFinished else { throw .alreadyFound }
            let tested = Set(session.underTest.flatMap { $0 })
            let untested = session.suspects.filter { group in !group.contains(where: tested.contains) }
            let remaining = session.cause.faultIsAmongTested(problemStillThere: problemStillThere) ? session.underTest : untested
            SuspectHalving.nextRound(&session, from: remaining)
            return try await saveAndApply(session, in: store, now: now)
        }
    }

    /// Applies the session's round again, as when something else applied the playset since.
    public func applyTroubleshootingRound(now: Date = .now) async throws(TroubleshootingFailure) -> TroubleshootingStep {
        try await serially { () async throws(TroubleshootingFailure) in
            guard let session = TroubleshootingStore(storage: roots.appStorage).read() else { throw .noSession }
            return TroubleshootingStep(session: session, apply: await applyRound(session, now: now))
        }
    }

    /// The **Apply preview** of the session's round: what applying it would change now. When it
    /// changes nothing, the round is what the game loads.
    public func troubleshootingRoundPreview() async -> ApplyPreview? {
        guard let session = troubleshootingSession() else { return nil }
        return await roundPreview(session)
    }

    /// Moves the round's ``TroubleshootingStage`` on as the game starts and quits, as Skyve
    /// does: once the game runs with the round in effect, it waits for the game to quit, then
    /// for the answer. A round still waiting as a **Pending apply** doesn't move on, since the
    /// game running then isn't playing it. Safe to call at any time and from more than one
    /// place: only the call that moves the round on to its answer says so. Returns `nil` when
    /// no session runs.
    @discardableResult
    public func followTroubleshootingGame() async -> TroubleshootingFollowing? {
        try? await serially { () async throws(TroubleshootingFailure) -> TroubleshootingFollowing? in
            let store = TroubleshootingStore(storage: roots.appStorage)
            guard var session = store.read() else { return nil }
            let unchanged = TroubleshootingFollowing(session: session, asksForAnswer: false)
            guard !session.isFinished else { return unchanged }
            let gameRunning = await processProbe.runningProcesses().isGameRunning
            switch (session.stage, gameRunning) {
            case (.waitingForLaunch, true):
                guard await roundPreview(session)?.changesNothing == true else { return unchanged }
                session.stage = .waitingForQuit
            case (.waitingForQuit, false):
                session.stage = .waitingForAnswer
            default:
                return unchanged
            }
            try save(session, in: store)
            return TroubleshootingFollowing(session: session, asksForAnswer: session.stage == .waitingForAnswer)
        }
    }

    /// Ends the session. ``TroubleshootingEnd/restore`` applies its playset as it is again, or
    /// as a **Pending apply** while the game runs. ``TroubleshootingEnd/keepRound`` edits the
    /// playset to what the round applies, leaving out its left-out entries and including its
    /// added ones, which the game-side files then already hold. With the closed write gate no
    /// round was ever applied, so it only ends the session and returns `nil`, as it does when
    /// the playset no longer exists. When the apply or edit fails otherwise, the session keeps
    /// running.
    @discardableResult
    public func stopTroubleshooting(_ end: TroubleshootingEnd, now: Date = .now) async throws(TroubleshootingFailure) -> ApplyOutcome? {
        let store = TroubleshootingStore(storage: roots.appStorage)
        let (session, outcome) = try await serially { () async throws(TroubleshootingFailure) in
            guard let session = store.read() else { throw .noSession }
            var outcome: ApplyOutcome?
            if end == .restore, writeGate.allowsWrites {
                do throws(ApplyFailure) {
                    outcome = try await applyNow(playsetNamed: session.playsetName, leavingOut: [], now: now)
                } catch .noSuchPlayset {
                    outcome = nil
                } catch {
                    throw .restore(error)
                }
            }
            do {
                try store.clear(gate: writeGate)
            } catch {
                throw .notSaved(reason: error.localizedDescription)
            }
            return (session, outcome)
        }
        // The session ended in the turn above, so no answer can apply another round between
        // it and the edit. The edit takes its own turn; if it fails, the session comes back.
        guard end == .keepRound, writeGate.allowsWrites else { return outcome }
        do throws(TroubleshootingFailure) {
            return try await keepRound(session)
        } catch {
            // Brought back in its own turn, and only when no session started since.
            _ = try? await serially { () async throws(TroubleshootingFailure) in
                guard store.read() == nil else { return }
                try save(session, in: store)
            }
            throw error
        }
    }

    // MARK: Helpers

    /// Runs `body` inside the write gate's one-at-a-time queue, so two answers, or an answer
    /// and an **Apply**, never mix.
    private func serially<Value: Sendable>(
        _ body: @Sendable () async throws(TroubleshootingFailure) -> Value
    ) async throws(TroubleshootingFailure) -> Value {
        try await writeGate.serialWrites.run {
            await Result { () async throws(TroubleshootingFailure) in try await body() }
        }.get()
    }

    private func saveAndApply(_ session: TroubleshootingSession, in store: TroubleshootingStore, now: Date) async throws(TroubleshootingFailure) -> TroubleshootingStep {
        try save(session, in: store)
        return TroubleshootingStep(session: session, apply: await applyRound(session, now: now))
    }

    private func save(_ session: TroubleshootingSession, in store: TroubleshootingStore) throws(TroubleshootingFailure) {
        do {
            try store.save(session, gate: writeGate)
        } catch {
            throw .notSaved(reason: roots.appStorage == nil ? "there is no app storage folder" : error.localizedDescription)
        }
    }

    private func roundPreview(_ session: TroubleshootingSession) async -> ApplyPreview? {
        await applyPreview(ofPlaysetNamed: session.playsetName, leavingOut: session.leftOutGamePaths, addingIn: session.addedGamePaths)
    }

    /// Edits the session's playset to its round: the left-out entries excluded, the added
    /// ones included, added mods **Enabled** as the round writes them. The edit applies the
    /// playset, which then changes nothing game-side once the round is in effect.
    private func keepRound(_ session: TroubleshootingSession) async throws(TroubleshootingFailure) -> ApplyOutcome? {
        let library = await library()
        let byGamePath = Dictionary(library.packages.map { ($0.gamePath.lowercased(), $0.id) }, uniquingKeysWith: { first, _ in first })
        func edits(_ item: TroubleshootingItem, included: Bool) -> [PlaysetEdit] {
            switch session.kind {
            case .mods:
                guard let id = byGamePath[item.gamePath.lowercased()] else { return [] }
                return included ? [.setModIncluded(id, true), .setModEnabled(id, true)] : [.setModIncluded(id, false)]
            case .assets:
                return [.setAssetIncluded(gamePath: item.gamePath, included)]
            }
        }
        let all = session.leftOut.flatMap { edits($0, included: false) } + session.added.flatMap { edits($0, included: true) }
        guard !all.isEmpty else { return nil }
        let outcome: PlaysetEditOutcome
        do throws(PlaysetEditFailure) {
            outcome = try await editPlayset(named: session.playsetName, all)
        } catch .noSuchPlayset {
            // A playset deleted since has nothing to keep the round in.
            return nil
        } catch {
            throw .keepRound(error)
        }
        switch outcome.apply {
        case .success(let applied)?: return applied
        case .failure(let failure)?: throw .restore(failure)
        case nil: return nil
        }
    }

    private func applyRound(_ session: TroubleshootingSession, now: Date) async -> Result<ApplyOutcome, ApplyFailure> {
        await Result { () async throws(ApplyFailure) in
            try await applyNow(playsetNamed: session.playsetName, leavingOut: session.leftOutGamePaths, addingIn: session.addedGamePaths, now: now)
        }
    }
}
