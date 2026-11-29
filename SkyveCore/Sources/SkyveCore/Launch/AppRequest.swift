import Foundation

/// Something asked of the app from outside: a `skyve-macos://` link or a command-line option.
public enum AppRequest: Sendable, Hashable {
    /// **Make current** this **Playset**, named as its file is.
    case makeCurrent(String)
    /// No playset has this name.
    case unknownPlayset(String)
    /// Launch the game with the **Current playset**'s launch options.
    case launch
    /// A `skyve-macos://` link the app doesn't know, as it arrived. The app says so instead
    /// of dropping it.
    case unknownLink(String)
    /// Skyve's own options, `-profile <name>`, `-launch` and `-noWindow`, run together.
    case skyveOptions(SkyveOptions)
}

/// Skyve's own command-line options, run together as Skyve runs them: apply the playset
/// `-profile` names, unasked, then launch for `-launch`, and for `-noWindow` do it without
/// showing the window, quitting afterwards when the app was started for it. Skyve sets a flag
/// for each, so their order doesn't matter, and the last `-profile` wins.
public struct SkyveOptions: Sendable, Hashable {
    /// The playset `-profile` names, as its file is named, or `nil` without `-profile`.
    public var playset: String?
    public var launches = false
    public var withoutWindow = false

    public init(playset: String? = nil, launches: Bool = false, withoutWindow: Bool = false) {
        self.playset = playset
        self.launches = launches
        self.withoutWindow = withoutWindow
    }
}

extension AppRequest {
    /// Whether the arguments ask for anything, so a start with them has something to hand
    /// to a copy of the app already running.
    public static func argumentsAskForRequests(_ arguments: [String]) -> Bool {
        let options = CommandLineOptions(arguments)
        return !options.own.isEmpty || options.skyve != nil
    }

    /// Whether the arguments hold Skyve's `-noWindow`, so the app starts without its window.
    public static func argumentsKeepWindowClosed(_ arguments: [String]) -> Bool {
        CommandLineOptions(arguments).skyve?.withoutWindow ?? false
    }
}

extension Core {
    /// The request a link asks for: `skyve-macos://playset/<name>` or `skyve-macos://launch`.
    /// Any other `skyve-macos:` link is an ``AppRequest/unknownLink(_:)``; `nil` only for a
    /// link of another scheme.
    public func request(from url: URL) -> AppRequest? {
        guard url.scheme?.lowercased() == "skyve-macos" else { return nil }
        let unknown = AppRequest.unknownLink(url.absoluteString)
        guard let route = url.host(percentEncoded: false) else { return unknown }
        var path = url.path(percentEncoded: true)
        if path.hasPrefix("/") { path.removeFirst() }
        if path.hasSuffix("/") { path.removeLast() }

        switch route.lowercased() {
        case "launch":
            return path.isEmpty ? .launch : unknown
        case "playset":
            // One path segment, decoded only after splitting, so an encoded `/` stays part of the name.
            guard !path.isEmpty, !path.contains("/"), let name = path.removingPercentEncoding else { return unknown }
            return playsetRequest(name)
        default:
            return unknown
        }
    }

    /// The requests the command-line options ask for. First ours, in order: `--playset <name>`
    /// (or `--playset=<name>`) and `--launch`. Then Skyve's `-profile <name>`, `-launch` and
    /// `-noWindow`, as one ``AppRequest/skyveOptions(_:)``, or as
    /// ``AppRequest/unknownPlayset(_:)`` alone when `-profile` names no playset. Pass the
    /// arguments without the executable path. Other arguments, such as the ones macOS and
    /// Xcode add, are ignored.
    public func requests(fromArguments arguments: [String]) -> [AppRequest] {
        let options = CommandLineOptions(arguments)
        var requests = options.own.map { option in
            switch option {
            case .playset(let name): playsetRequest(name)
            case .launch: AppRequest.launch
            }
        }
        if var skyve = options.skyve {
            if let name = skyve.playset {
                // A playset named back is the whole request: nothing launches without it.
                guard case .makeCurrent(let found) = playsetRequest(name) else {
                    return requests + [.unknownPlayset(name)]
                }
                skyve.playset = found
            }
            requests.append(.skyveOptions(skyve))
        }
        return requests
    }

    private func playsetRequest(_ name: String) -> AppRequest {
        PlaysetsReader.playsetFile(named: name, in: roots)
            .map { .makeCurrent(PlaysetsReader.playsetName(of: $0)) } ?? .unknownPlayset(name)
    }
}

/// The command-line options, read without the roots: ours, and Skyve's.
private struct CommandLineOptions {
    /// One of this app's own options.
    enum OwnOption {
        case playset(String)
        case launch
    }

    var own: [OwnOption] = []
    /// Skyve's options, with the playset as typed.
    var skyve: SkyveOptions?

    init(_ arguments: [String]) {
        var skyveArguments: [String] = []
        var remaining = arguments[...]
        while let argument = remaining.popFirst() {
            if argument == "--launch" {
                own.append(.launch)
            } else if argument == "--playset" {
                guard let name = remaining.first, !name.hasPrefix("--") else { continue }
                remaining.removeFirst()
                own.append(.playset(name))
            } else if argument.hasPrefix("--playset=") {
                let name = String(argument.dropFirst("--playset=".count))
                if !name.isEmpty { own.append(.playset(name)) }
            } else if !argument.hasPrefix("--") {
                skyveArguments.append(argument)
            }
        }
        skyve = Self.skyveOptions(in: skyveArguments)
    }

    /// Skyve's reading: the arguments joined with spaces and cut at each `-`, each piece
    /// matched by its start, ignoring case, with the rest of the piece as the option's value.
    /// Here only a `-` that starts a word cuts, so `-profile Yo-test` names Yo-test, where
    /// Skyve reads Yo.
    private static func skyveOptions(in arguments: [String]) -> SkyveOptions? {
        var pieces: [String] = []
        var previous: Character = " "
        for character in arguments.joined(separator: " ") {
            if character == "-", previous.isWhitespace {
                pieces.append("")
            } else if !pieces.isEmpty {
                pieces[pieces.count - 1].append(character)
            }
            previous = character
        }

        var options = SkyveOptions()
        var found = false
        for piece in pieces {
            if let value = value(of: "profile", in: piece) {
                options.playset = value.isEmpty ? nil : value
                found = true
            } else if value(of: "launch", in: piece) != nil {
                options.launches = true
                found = true
            } else if value(of: "noWindow", in: piece) != nil {
                options.withoutWindow = true
                found = true
            }
        }
        return found ? options : nil
    }

    private static func value(of option: String, in piece: String) -> String? {
        guard let range = piece.range(of: option, options: [.caseInsensitive, .anchored]) else { return nil }
        return piece[range.upperBound...].trimmingCharacters(in: .whitespaces)
    }
}
