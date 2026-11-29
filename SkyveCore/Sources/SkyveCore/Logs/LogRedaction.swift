import Foundation

/// Takes personal data out of the log bundle, by the rules the fixtures' leak check uses:
///
/// - every home path, `/Users/<name>` or `\Users\<name>` in any case, becomes `~`;
/// - Steam ids (`7656119…`, 17 digits) become `76561190000000000`;
/// - Steam account ids become `10000000`: in `[U:1:<id>]`, `userdata/<id>`, a Workshop record's
///   `subscribedby`, and, as whole numbers, the accounts signed in to Steam on this Mac and the
///   ones that subscribed to the installed items;
/// - `STEAM_0:1:2345` ids become `STEAM_0:0:0`;
/// - the usernames of this Mac's user and of the roots' home folders, and the account and
///   profile names signed in to Steam, become `user`;
/// - Paradox account entries (`pdx_acc…`, `pdxLogin…`) become `[Paradox account]`.
struct LogRedaction: Sendable {
    /// Usernames to replace as whole words, ignoring case.
    var usernames: [String]
    /// 32-bit Steam account ids to replace as whole numbers.
    var steamAccounts: Set<String>

    /// What every Steam id and account id becomes: the placeholders the fixtures use.
    static let placeholderSteamID = "76561190000000000"
    static let placeholderAccount = "10000000"

    /// The difference between a 64-bit Steam id and its 32-bit account id.
    static let steamIDBase: UInt64 = 76_561_197_960_265_728

    init(usernames: [String], steamAccounts: Set<String>) {
        self.usernames = Array(Set(usernames.filter { $0.count >= 2 })).sorted { $0.count > $1.count }
        self.steamAccounts = steamAccounts
    }

    /// The rules for this Mac: its user, the home folders the roots are in, the accounts in
    /// Steam's `config/loginusers.vdf` and the subscribers in the **Workshop record**.
    init(roots: Roots) {
        let paths = roots.everyRoot.map { $0.path(percentEncoded: false) }
            + [roots.seenByGame.gameInstall, roots.seenByGame.workshop, roots.seenByGame.gameData]
        let homeNames = paths.compactMap { path -> String? in
            let parts = path.split(separator: "/")
            guard parts.count > 1, parts[0].lowercased() == "users" else { return nil }
            return String(parts[1])
        }
        let steamUsers = Self.steamUsers(in: roots)
        self.init(usernames: [NSUserName()] + homeNames + steamUsers.names, steamAccounts: Self.accounts(in: roots, signedIn: steamUsers.accounts))
    }

    /// The accounts in Steam's `config/loginusers.vdf`: their 32-bit ids and their account
    /// and profile names.
    private static func steamUsers(in roots: Roots) -> (accounts: Set<String>, names: [String]) {
        guard let data = try? Data(contentsOf: roots.steam.appending(path: "config/loginusers.vdf")) else { return ([], []) }
        let users = KeyValues(parsing: String(decoding: data, as: UTF8.self))
        var accounts: Set<String> = []
        var names: [String] = []
        for (key, user) in (users["users"] ?? users).entries {
            if let id = UInt64(key), id > steamIDBase { accounts.insert(String(id - steamIDBase)) }
            names += ["AccountName", "PersonaName"].compactMap { user[$0]?.value }
        }
        return (accounts, names)
    }

    private static func accounts(in roots: Roots, signedIn: Set<String>) -> Set<String> {
        var accounts = signedIn
        if let data = try? Data(contentsOf: WorkshopRecord.file(forWorkshop: roots.workshop)) {
            let text = String(decoding: data, as: UTF8.self)
            for match in text.matches(of: /"subscribedby"\s+"(\d+)"/) { accounts.insert(String(match.output.1)) }
        }
        return accounts
    }

    func redact(_ text: String) -> String {
        var text = text
        text = Self.replace(#"[/\\]+users[/\\]+[^/\\\s"'<>]+"#, in: text, with: "~", ignoringCase: true)
        text = Self.replace(#"(?<!\d)7656119\d{10}(?!\d)"#, in: text, with: Self.placeholderSteamID)
        text = Self.replace(#"STEAM_[0-5]:[01]:\d+"#, in: text, with: "STEAM_0:0:0")
        text = Self.replace(#"\[U:1:\d+\]"#, in: text, with: "[U:1:\(Self.placeholderAccount)]")
        text = Self.replace(#"(?<=userdata[/\\]{1,4})\d+"#, in: text, with: Self.placeholderAccount, ignoringCase: true)
        text = Self.replace(#"(?<="subscribedby"\s{1,16}")\d+"#, in: text, with: Self.placeholderAccount)
        if !steamAccounts.isEmpty {
            let alternatives = steamAccounts.sorted().joined(separator: "|")
            text = Self.replace("(?<!\\d)(?:\(alternatives))(?!\\d)", in: text, with: Self.placeholderAccount)
        }
        for name in usernames {
            text = Self.replace("\\b\(NSRegularExpression.escapedPattern(for: name))\\b", in: text, with: "user", ignoringCase: true)
        }
        return Self.replace(#"pdx_acc\w*|pdxLogin\w*"#, in: text, with: "[Paradox account]")
    }

    /// `NSRegularExpression` rather than Swift `Regex`: the logs run to megabytes.
    private static func replace(_ pattern: String, in text: String, with replacement: String, ignoringCase: Bool = false) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: ignoringCase ? [.caseInsensitive] : []) else { return text }
        return expression.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: NSRegularExpression.escapedTemplate(for: replacement)
        )
    }
}
