import CryptoKit
import Foundation

/// Something personal found in a fixture file.
public struct Leak: Sendable, Equatable, CustomStringConvertible {
    public enum Kind: Sendable, Equatable {
        /// A home path for any user other than `fixture`.
        case homePath
        /// The username of whoever runs the scan.
        case username
        /// A real Steam id.
        case steamId
        /// A real 32-bit Steam account id: a Workshop record's `subscribedby`, a Steam
        /// `userdata/<id>` folder, a `[U:1:<id>]` id, or a known account id anywhere.
        case steamAccount
        /// A Paradox account entry, such as the session ids and login state in
        /// `userGameState.cgs`.
        case paradoxAccount
        /// The id or name of a real item, author or account that the fixtures held before they
        /// were anonymized, in a file's contents or its path. The match is its digest.
        case retiredItem
    }

    public var file: String
    public var kind: Kind
    public var match: String

    public var description: String { "\(file): \(kind) \(match)" }
}

/// Finds personal data in fixture files: home paths other than `/Users/fixture`, the current
/// username, Steam ids, Steam account ids, Paradox account entries and, when given their
/// digests, retired items.
///
/// Files are read as bytes and decoded as UTF-8, so binary files are scanned too.
public struct LeakScanner: Sendable {
    public var currentUsername: String
    /// Real 32-bit Steam account ids, such as those the capture read from the live Workshop
    /// record. Each is flagged wherever it appears as a whole number.
    public var knownSteamAccounts: Set<String>
    /// The ``RetiredItems`` digests to flag. Empty for a capture, whose output is real data.
    public var retiredItems: RetiredItems

    public init(currentUsername: String, knownSteamAccounts: Set<String> = [], retiredItems: RetiredItems = RetiredItems(digests: [])) {
        self.currentUsername = currentUsername
        self.knownSteamAccounts = knownSteamAccounts.subtracting([FixtureLayout.steamAccount])
        self.retiredItems = retiredItems
    }

    /// Scans every regular file under a folder.
    public func scan(folder: URL) throws -> [Leak] {
        let base = folder.standardizedFileURL.path(percentEncoded: false)
        var leaks: [Leak] = []
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path(percentEncoded: false)
            let relative = path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
            leaks += try self.leaks(in: Data(contentsOf: url), file: relative)
            leaks += retiredItems.matches(in: relative).map { Leak(file: relative, kind: .retiredItem, match: $0) }
        }
        return leaks
    }

    /// Scans one file's bytes.
    public func leaks(in data: Data, file: String) -> [Leak] {
        let text = String(decoding: data, as: UTF8.self)
        var leaks: [Leak] = []

        let homePath = /[\/\\]+users[\/\\]+(?!fixture(?![\w.-]))[^\/\\\s"'<]+/.ignoresCase()
        for match in text.matches(of: homePath) {
            leaks.append(Leak(file: file, kind: .homePath, match: String(match.output)))
        }

        if let username = usernamePattern {
            for match in text.matches(of: username) where !isInsideHomePath(match.range, in: text) {
                leaks.append(Leak(file: file, kind: .username, match: String(text[match.range])))
            }
        }

        for match in text.matches(of: /(?:^|\D)(7656119(?!0{7})\d{10})(?!\d)/) {
            leaks.append(Leak(file: file, kind: .steamId, match: String(match.output.1)))
        }
        for form in Self.steamAccountForms {
            for match in text.matches(of: form) where match.output.1 != FixtureLayout.steamAccount {
                leaks.append(Leak(file: file, kind: .steamAccount, match: String(match.output.1)))
            }
        }
        if !knownSteamAccounts.isEmpty {
            for match in text.matches(of: /(?:^|\D)(\d+)/) where knownSteamAccounts.contains(String(match.output.1)) {
                leaks.append(Leak(file: file, kind: .steamAccount, match: String(match.output.1)))
            }
        }

        for match in text.matches(of: /pdx_acc\w*|pdxLogin\w*/) {
            leaks.append(Leak(file: file, kind: .paradoxAccount, match: String(match.output)))
        }
        leaks += retiredItems.matches(in: text).map { Leak(file: file, kind: .retiredItem, match: $0) }
        return leaks
    }

    /// The Workshop record's `"subscribedby"` value: the account that subscribed to an item.
    static var subscriber: Regex<(Substring, Substring)> { /"subscribedby"\s+"(\d+)"/ }

    /// The forms in which Steam files hold a 32-bit account id, with the id captured.
    private static var steamAccountForms: [Regex<(Substring, Substring)>] {
        [
            subscriber,
            /userdata[\/\\]+(\d+)(?!\d)/.ignoresCase(),
            /\[U:1:(\d+)\]/,
        ]
    }

    /// The current username as a whole word, ignoring case. `nil` when there is nothing to look for.
    private var usernamePattern: Regex<AnyRegexOutput>? {
        guard !currentUsername.isEmpty, currentUsername != FixtureLayout.username else { return nil }
        let escaped = NSRegularExpression.escapedPattern(for: currentUsername)
        return try? Regex(#"\b"# + escaped + #"\b"#).ignoresCase()
    }

    /// A username that is part of a home path is already reported as ``Leak/Kind/homePath``.
    private func isInsideHomePath(_ range: Range<String.Index>, in text: String) -> Bool {
        let before = text[..<range.lowerBound].lowercased()
        return before.hasSuffix("users/") || before.hasSuffix(#"users\"#)
    }
}
