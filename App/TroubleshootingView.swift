import SkyveCore
import SwiftUI

/// The **Troubleshooting session** as one grouped form: before one starts, its options, the
/// plan and its suspects; while one runs, the question, the session, the set under test and the
/// round's **Apply preview**.
///
/// With the closed write gate the rounds are never applied: each still shows its preview, and
/// answering steps the session in the app's own storage only.
struct TroubleshootingView: View {
    let model: AppModel
    @Environment(AppRouter.self) private var router
    @State private var kind: TroubleshootingKind = .mods
    @State private var cause: TroubleshootingCause = .includedItem
    @State private var state: TroubleshootingState?
    /// Goes up after each start, answer or stop, so the state is read again.
    @State private var revision = 0

    var body: some View {
        Group {
            switch state {
            case nil:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .idle(let plan)?:
                StartForm(model: model, kind: $kind, cause: $cause, plan: plan) { revision += 1 }
            case .running(let session, let preview)?:
                SessionForm(model: model, session: session, preview: preview) { revision += 1 }
            }
        }
        .navigationTitle("Troubleshooting")
        .navigationSubtitle(subtitle)
        .task(id: StateKey(kind: kind, cause: cause, preview: model.previewRevision, revision: revision, gameRunning: model.coexistence?.processes.isGameRunning)) {
            let fresh = await TroubleshootingState.read(model.core, router: router, kind: kind, cause: cause)
            if fresh != state { state = fresh }
        }
    }

    /// The running session's round, or that its suspect was found.
    private var subtitle: String {
        guard case .running(let session, _)? = state else { return "" }
        if session.found != nil { return "Found" }
        return session.round == 0 ? "" : "Round \(session.round) of at most \(session.totalRounds)"
    }
}

private struct StateKey: Hashable {
    let kind: TroubleshootingKind
    let cause: TroubleshootingCause
    let preview: Int
    let revision: Int
    /// The round's stage follows the game starting and quitting.
    let gameRunning: Bool?
}

private enum TroubleshootingState: Equatable {
    case idle(Result<TroubleshootingPlan, TroubleshootingFailure>)
    case running(TroubleshootingSession, ApplyPreview?)

    static func read(_ core: Core, router: AppRouter, kind: TroubleshootingKind, cause: TroubleshootingCause) async -> TroubleshootingState {
        if let following = await core.followTroubleshootingGame() {
            // The follower may have missed it: the call that moves the round on asks.
            if following.asksForAnswer { router.show(.troubleshooting) }
            return .running(following.session, await core.troubleshootingRoundPreview())
        }
        return .idle(await Result { () async throws(TroubleshootingFailure) in try await core.troubleshootingPlan(kind, cause: cause) })
    }
}

// MARK: - Before a session

private struct StartForm: View {
    let model: AppModel
    @Binding var kind: TroubleshootingKind
    @Binding var cause: TroubleshootingCause
    let plan: Result<TroubleshootingPlan, TroubleshootingFailure>
    let changed: () -> Void
    @Environment(AppRouter.self) private var router
    @State private var failure: String?
    @State private var isStarting = false
    /// What Skyve offers before a session, asked one at a time.
    @State private var offer: StartOffer?

    var body: some View {
        Form {
            Section {
                Picker("What's wrong", selection: $cause) {
                    Text("A mod or asset in the playset causes a problem").tag(TroubleshootingCause.includedItem)
                    Text("A problem started after recent downloads or updates").tag(TroubleshootingCause.recentItem)
                    Text("The game lacks something the playset leaves out").tag(TroubleshootingCause.leftOutItem)
                }
                .pickerStyle(.radioGroup)
                Picker("Look for", selection: $kind) {
                    Text("A mod").tag(TroubleshootingKind.mods)
                    Text("An asset").tag(TroubleshootingKind.assets)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            } header: {
                Text("Options")
            } footer: {
                Text(cause.explanation)
            }
            switch plan {
            case .failure(let failure):
                Section("Plan") {
                    Label(failure.message, systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            case .success(let plan):
                Section {
                    LabeledContent("Playset", value: plan.playsetName)
                    LabeledContent("Suspects", value: "\(plan.suspects.flatMap { $0 }.count)")
                    LabeledContent("Rounds", value: "at most \(plan.totalRounds)")
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                } header: {
                    Text("Plan")
                } footer: {
                    HStack {
                        Spacer()
                        Button("Start Troubleshooting") {
                            Task { await check() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(plan.suspects.isEmpty || isStarting)
                        .help(model.coexistence.previewOnlyHelp(otherwise: "Starts the session with its first round"))
                    }
                }
                SuspectSections(lists: [("Suspects", plan.suspects)])
            }
        }
        .formStyle(.grouped)
        .alert(offer?.title ?? "", isPresented: Binding(isPresent: $offer), presenting: offer) { offer in
            switch offer {
            case .compatibilityReport(_, let checks):
                Button("View Compatibility Report") { router.show(.compatibility) }
                Button("Continue") { Task { await afterCompatibilityReport(checks) } }
            case .brokenDownloads(let broken):
                Button("Download Again") { Task { await redownload(broken) } }
                Button("Continue") { Task { await start() } }
            }
        } message: { offer in
            Text(offer.message)
        }
    }

    /// Skyve's order: the Compatibility report first, then broken downloads, then the session.
    private func check() async {
        isStarting = true
        defer { isStarting = false }
        let checks = await model.core.troubleshootingChecks(cause)
        if !checks.packagesNeedingAction.isEmpty {
            offer = .compatibilityReport(count: checks.packagesNeedingAction.count, checks)
        } else {
            await afterCompatibilityReport(checks)
        }
    }

    private func afterCompatibilityReport(_ checks: TroubleshootingChecks) async {
        if checks.brokenDownloads.isEmpty {
            await start()
        } else {
            offer = .brokenDownloads(checks.brokenDownloads)
        }
    }

    /// Skyve's clean re-download: the folders go to the Trash and Steam downloads them again.
    /// No session starts, since the download may fix the problem.
    private func redownload(_ broken: [BrokenDownload]) async {
        do throws(WriteFailure) {
            let outcome = try await model.core.cleanRedownload(broken.map(\.id), trash: AppSetup.current.trash)
            try? await WorkshopSteamCommand.run(outcome.downloads)
            failure = outcome.trash.failed.first.map { "Couldn't move \($0.item.lastPathComponent) to the Trash: \($0.reason)" }
        } catch {
            failure = error.message
        }
        changed()
    }

    private func start() async {
        isStarting = true
        defer { isStarting = false }
        do throws(TroubleshootingFailure) {
            _ = try await model.core.startTroubleshooting(kind, cause: cause)
            failure = nil
        } catch {
            failure = error.message
        }
        changed()
    }
}

// MARK: - During a session

private struct SessionForm: View {
    let model: AppModel
    let session: TroubleshootingSession
    let preview: ApplyPreview?
    let changed: () -> Void
    @State private var failure: String?
    @State private var isWorking = false

    var body: some View {
        Form {
            if session.found == nil {
                Section(session.cause.question) {
                    StageStatus(stage: session.stage)
                    RoundStatus(model: model, preview: preview)
                    HStack {
                        Button(session.cause.yesAnswer) { Task { await answer(true) } }
                        Button(session.cause.noAnswer) { Task { await answer(false) } }
                        Spacer()
                        Button("Apply Round Again") { Task { await reapply() } }
                            .disabled(preview?.changesNothing != false || model.coexistence?.readOnlyReason != nil)
                            .help(model.coexistence.previewOnlyHelp(otherwise: "Applies the round to the game-side files again"))
                    }
                    .disabled(isWorking)
                }
            }
            Section {
                LabeledContent("Playset", value: session.playsetName)
                LabeledContent("Looking for", value: session.cause.lookingFor(session.kind))
                LabeledContent("Round", value: session.round == 0 ? "None needed" : "\(session.round) of at most \(session.totalRounds)")
                LabeledContent("Suspects left", value: "\(session.suspects.flatMap { $0 }.count)")
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            } header: {
                Text("Session")
            } footer: {
                HStack {
                    Spacer()
                    Button(session.isFinished ? "Stop and Keep This" : "Stop and Keep This Round") { Task { await stop(.keepRound) } }
                        .help(session.isFinished
                            ? "Edits \(session.playsetName) so it keeps what the game loads now"
                            : "Edits \(session.playsetName) to this round's selection, so the game keeps loading it")
                        .disabled(isWorking)
                    Button("Stop and Restore \(session.playsetName)", role: .destructive) { Task { await stop(.restore) } }
                        .disabled(isWorking)
                        .help(model.coexistence.previewOnlyHelp(otherwise: "Applies \(session.playsetName) as it was before the session"))
                }
            }
            if let found = session.found {
                Section {
                    ForEach(found, id: \.self) { item in
                        Label(item.name, systemImage: "scope").help(item.relativePath)
                    }
                    RoundStatus(model: model, preview: preview)
                } header: {
                    Text("Found")
                } footer: {
                    VStack(alignment: .trailing) {
                        Group {
                            if found.count > 1 {
                                Text("Each of these mods needs or is needed by another here, so they were always tested together.")
                            }
                            Text(session.cause.addsSuspects
                                ? "The game loads \(session.playsetName) with this added until you stop. Keep it to edit the playset to match, or restore the playset as it is."
                                : "The game loads \(session.playsetName) without this until you stop. Keep it to edit the playset to match, or restore the playset as it is.")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Apply Again") { Task { await reapply() } }
                            .disabled(isWorking || preview?.changesNothing != false || model.coexistence?.readOnlyReason != nil)
                            .help(model.coexistence.previewOnlyHelp(otherwise: "Applies the round to the game-side files again"))
                    }
                }
            } else {
                SuspectSections(lists: session.cause.addsSuspects
                    ? [("Added this round", session.underTest)]
                    : [("Kept this round", session.underTest), ("Left out this round", session.leftOut.map { [$0] })])
            }
            if let preview, !preview.changesNothing {
                ApplyPreviewSections(preview: preview)
            }
        }
        .formStyle(.grouped)
    }

    private func answer(_ stillThere: Bool) async {
        await run { () async throws(TroubleshootingFailure) in
            _ = try await model.core.answerTroubleshooting(problemStillThere: stillThere)
        }
    }

    private func reapply() async {
        await run { () async throws(TroubleshootingFailure) in
            if case .failure(let error) = try await model.core.applyTroubleshootingRound().apply {
                failure = error.message
            }
        }
    }

    private func stop(_ end: TroubleshootingEnd) async {
        await run { () async throws(TroubleshootingFailure) in
            try await model.core.stopTroubleshooting(end)
        }
    }

    private func run(_ body: () async throws(TroubleshootingFailure) -> Void) async {
        isWorking = true
        defer { isWorking = false }
        failure = nil
        do throws(TroubleshootingFailure) {
            try await body()
        } catch {
            failure = error.message
        }
        changed()
    }
}

/// Where the round is as the game starts and quits. The answer can be given at any stage.
private struct StageStatus: View {
    let stage: TroubleshootingStage

    var body: some View {
        switch stage {
        case .waitingForLaunch:
            Label("Waiting for the game to start with this round", systemImage: "play.circle")
        case .waitingForQuit:
            Label("The game is running: check, then quit the game", systemImage: "gamecontroller")
        case .waitingForAnswer:
            Label("The game has quit: answer below", systemImage: "questionmark.circle")
                .foregroundStyle(.tint)
        }
    }
}

/// Whether the game loads the round now: the round's preview changes nothing once it is
/// applied, and something else, such as another **Apply**, can undo it.
private struct RoundStatus: View {
    let model: AppModel
    let preview: ApplyPreview?

    var body: some View {
        if preview?.changesNothing == true {
            Label("The game-side files hold this round", systemImage: "checkmark.circle")
        } else if let pending = model.pendingApply.pending, pending.isTroubleshootingRound {
            Label("Pending: this round applies once the game and Skyve.exe have quit", systemImage: "clock")
                .foregroundStyle(.secondary)
        } else if model.coexistence?.readOnlyReason != nil {
            Text("Preview only: Read-only mode doesn't apply the round")
                .foregroundStyle(.secondary)
        } else {
            Label("The game-side files don't hold this round; apply it again", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }
}
/// Suspect groups as form sections, one per list with its count; a group is the mods that
/// need each other, so are always tested together, and shows as one row.
private struct SuspectSections: View {
    let lists: [(title: String, groups: [[TroubleshootingItem]])]

    var body: some View {
        ForEach(lists.indices, id: \.self) { list in
            let groups = lists[list].groups
            if !groups.isEmpty {
                Section("\(lists[list].title) (\(groups.flatMap { $0 }.count))") {
                    ForEach(groups.indices, id: \.self) { index in
                        let group = groups[index]
                        LabeledContent {
                            Text(group.map(\.relativePath).joined(separator: ", "))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } label: {
                            Text(group.map(\.name).formatted(.list(type: .and)))
                                .lineLimit(1)
                        }
                        .help(group.map(\.relativePath).joined(separator: "\n"))
                    }
                }
            }
        }
    }
}

private extension TroubleshootingCause {
    var explanation: String {
        switch self {
        case .includedItem:
            "Each round applies the current playset with half of the remaining suspects left out. Start the game, then say whether the problem is still there. Required mods always stay. Stopping keeps the round in the playset, or applies the playset as it is again."
        case .recentItem:
            "Only the playset's mods or assets with a file changed since midnight seven days ago are suspects. Each round leaves half of them out. Required mods always stay. Stopping keeps the round in the playset, or applies the playset as it is again."
        case .leftOutItem:
            "The suspects are the installed mods or assets the playset leaves out. Each round applies the current playset with half of them added. Start the game, then say whether the item is still lacking. Stopping keeps the round in the playset, or applies the playset as it is again."
        }
    }

    var question: String {
        addsSuspects
            ? "Start the game with this round. Is the item still lacking?"
            : "Start the game with this round. Is the problem still there?"
    }

    var yesAnswer: String { addsSuspects ? "Yes, Still Lacking" : "Yes, Still There" }
    var noAnswer: String { addsSuspects ? "No, It's There" : "No, It's Gone" }

    func lookingFor(_ kind: TroubleshootingKind) -> String {
        switch (self, kind) {
        case (.includedItem, .mods): "A mod causing a problem"
        case (.includedItem, .assets): "An asset causing a problem"
        case (.recentItem, .mods): "A recently changed mod causing a problem"
        case (.recentItem, .assets): "A recently changed asset causing a problem"
        case (.leftOutItem, .mods): "A mod the playset leaves out"
        case (.leftOutItem, .assets): "An asset the playset leaves out"
        }
    }
}

/// What the start form offers before a session starts, as Skyve does.
private enum StartOffer {
    case compatibilityReport(count: Int, TroubleshootingChecks)
    case brokenDownloads([BrokenDownload])

    var title: String {
        switch self {
        case .compatibilityReport(let count, _): count == 1 ? "1 item needs action first" : "\(count) items need action first"
        case .brokenDownloads(let broken): broken.count == 1 ? "1 download looks broken" : "\(broken.count) downloads look broken"
        }
    }

    var message: String {
        switch self {
        case .compatibilityReport:
            "The Compatibility report says items in the playset need action. Fixing them may solve the problem without troubleshooting."
        case .brokenDownloads(let broken):
            "These Workshop items don't hold as many bytes as the Workshop says: \(broken.map(\.name).formatted(.list(type: .and))). Download Again moves their folders to the Trash and asks Steam to download them again."
        }
    }
}

private extension Coexistence? {
    /// The help text of a control whose round is only previewed in **Read-only mode**.
    func previewOnlyHelp(otherwise: String) -> String {
        self?.readOnlyReason.map { "Preview only: \($0.message)" } ?? otherwise
    }
}
