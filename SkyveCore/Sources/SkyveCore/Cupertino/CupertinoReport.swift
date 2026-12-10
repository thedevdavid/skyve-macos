/// The **Cupertino report**: what Cupertino did in its last game session, as it wrote it to
/// `Cupertino/report.json` in the **Game data folder**.
///
/// It is read tolerantly. Unknown fields are ignored, unknown states are kept as written, a
/// fix or check entry of the wrong shape is skipped on its own, and a newer schema is still
/// read as far as it matches.
public struct CupertinoReport: Sendable, Equatable {
    /// The newest schema this app was written against.
    public static let knownSchema = 1

    /// Cupertino's file version, such as `0.9.7.14`.
    public var version: String?
    /// The report's schema number.
    public var schema: Int?
    /// The game, renderer and Mac Cupertino ran on, as one line.
    public var platform: String?
    /// Whether Cupertino started in safe mode, with its fixes held back.
    public var isSafeMode: Bool
    /// The **Playset** Cupertino saw as current.
    public var playset: String?
    public var fixes: [Fix]
    public var checks: [Check]

    /// Whether the report uses a schema newer than ``knownSchema``, so parts of it may not show.
    public var isNewerSchema: Bool { (schema ?? 0) > Self.knownSchema }

    /// The fixes that are active in the game.
    public var appliedFixes: [Fix] { fixes.filter(\.state.isApplied) }

    /// The fixes whose apply threw and were rolled back.
    public var failedFixes: [Fix] { fixes.filter { $0.state == .failed } }

    /// The checks that warned or failed, mod advisories included.
    public var warnings: [Check] { checks.filter(\.status.needsAttention) }

    /// The checks about one particular mod that didn't warn or fail: things worth knowing.
    public var modAdvisories: [Check] { checks.filter { $0.isModAdvisory && !$0.status.needsAttention } }

    /// The general checks that passed, did not apply, or have a status this app doesn't know.
    public var passedChecks: [Check] { checks.filter { !$0.isModAdvisory && !$0.status.needsAttention } }

    /// One of Cupertino's fixes, and the state it ended the session in.
    public struct Fix: Sendable, Equatable, Identifiable {
        /// The fix's catalog id, such as `sample.fix-03`.
        public var id: String
        public var state: FixState
        /// Why it ended in that state, when Cupertino said.
        public var reason: String?
    }

    /// The state a fix ended the session in, named as Cupertino names it.
    public enum FixState: Sendable, Hashable {
        case notApplicable
        case applied
        /// Applied to a mod build that drifted from the one it was tested on.
        case appliedTentative
        case skipped
        case failed
        case disabled
        /// Another mod already does the same thing.
        case superseded
        case needsRestart
        /// The target mod updated past the tested versions.
        case needsReverification
        /// A state this app doesn't know, as written.
        case other(String)

        init(_ name: String) {
            self = switch name {
            case "NotApplicable": .notApplicable
            case "Applied": .applied
            case "AppliedTentative": .appliedTentative
            case "Skipped": .skipped
            case "Failed": .failed
            case "Disabled": .disabled
            case "Superseded": .superseded
            case "NeedsRestart": .needsRestart
            case "NeedsReverification": .needsReverification
            default: .other(name)
            }
        }

        public var isApplied: Bool { self == .applied || self == .appliedTentative }
    }

    /// One of Cupertino's launch checks.
    public struct Check: Sendable, Equatable {
        /// The check's name, such as `scan.winforms` or `advisory.sample-08`.
        /// A check can appear more than once, each time about different mods.
        public var name: String
        public var status: CheckStatus
        public var detail: String?

        /// Whether the check is about one particular mod. Cupertino names those `advisory.…`.
        public var isModAdvisory: Bool { name.hasPrefix(Self.advisoryPrefix) }

        /// The start of a mod advisory's name; the rest is its id in the **Fix catalog**.
        static let advisoryPrefix = "advisory."
    }

    /// A check's result, named as Cupertino names it.
    public enum CheckStatus: Sendable, Hashable {
        case notApplicable
        case pass
        case warn
        case fail
        /// A status this app doesn't know, as written.
        case other(String)

        init(_ name: String) {
            self = switch name {
            case "NotApplicable": .notApplicable
            case "Pass": .pass
            case "Warn": .warn
            case "Fail": .fail
            default: .other(name)
            }
        }

        public var needsAttention: Bool { self == .warn || self == .fail }
    }
}

extension CupertinoReport {
    /// Why a file at the report's path is not a report.
    struct Unreadable: Error {
        var reason: String
    }

    /// Reads the report from its bytes.
    init(parsing bytes: some Collection<UInt8>) throws(Unreadable) {
        let json: NewtonsoftJSON
        do {
            json = try NewtonsoftJSON(parsing: bytes)
        } catch {
            throw Unreadable(reason: "It isn't valid JSON: \(error).")
        }
        guard case .object = json else { throw Unreadable(reason: "It isn't a JSON object.") }
        if let tool = json["tool"]?.string, tool != "Cupertino" {
            throw Unreadable(reason: "It was written by \(tool), not Cupertino.")
        }
        version = json["version"]?.string
        schema = json["schema"]?.integer()
        platform = json["platform"]?.string
        isSafeMode = json["safeMode"]?.bool ?? false
        playset = json["playset"]?.string
        fixes = (json["fixes"]?.array ?? []).compactMap { entry in
            guard let id = entry["id"]?.string, let state = entry["state"]?.string else { return nil }
            return Fix(id: id, state: FixState(state), reason: entry["reason"]?.string)
        }
        checks = (json["issues"]?.array ?? []).compactMap { entry in
            guard let name = entry["check"]?.string, let status = entry["status"]?.string else { return nil }
            return Check(name: name, status: CheckStatus(status), detail: entry["detail"]?.string)
        }
    }
}
