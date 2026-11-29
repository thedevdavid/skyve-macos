import Foundation

/// The fields of a playset file that the core reads. The whole document stays in its
/// ``NewtonsoftJSON`` tree, so fields not read here are kept for a later writer.
///
/// Like Newtonsoft, a missing field takes its default. A field of the wrong type is an error.
struct PlaysetFields {
    struct Entry {
        var relativePath: String
        var workshopID: UInt64?
        var isEnabled: Bool
    }

    struct ShapeError: Error, CustomStringConvertible {
        var field: String
        var description: String { "\(field) has an unexpected value" }
    }

    var isTemporary: Bool
    /// `nil` when the playset has never been used (.NET's `DateTime.MinValue`).
    var lastUsed: Date?
    var mods: [Entry]
    var assets: [Entry]
    var excludedDLCs: [UInt32]
    var launchOptions: LaunchOptions
    var loadingScreenModSettings: LoadingScreenModSettings?
    var isFavorite: Bool
    var color: PlaysetColor?
    var usage: PlaysetUsage

    init(_ document: NewtonsoftJSON) throws(ShapeError) {
        guard case .object = document else { throw ShapeError(field: "The playset") }
        isTemporary = try Self.bool(document["Temporary"], field: "Temporary") ?? false
        mods = try Self.entries(document["Mods"], field: "Mods")
        assets = try Self.entries(document["Assets"], field: "Assets")

        excludedDLCs = try Self.array(document["ExcludedDLCs"], field: "ExcludedDLCs").map { (value) throws(ShapeError) in
            guard let id = value.integer(as: UInt32.self) else { throw ShapeError(field: "ExcludedDLCs") }
            return id
        }

        switch document["LastUsed"] {
        case nil, .null?: lastUsed = nil
        case .string(let lexeme)?:
            guard let date = DotNetDate(lexeme.decoded) else { throw ShapeError(field: "LastUsed") }
            lastUsed = date.isMinValue ? nil : date.date
        default: throw ShapeError(field: "LastUsed")
        }

        launchOptions = try Self.launchOptions(document["LaunchSettings"])
        loadingScreenModSettings = try Self.loadingScreenModSettings(document["LsmSettings"])
        isFavorite = try Self.bool(document["IsFavorite"], field: "IsFavorite") ?? false
        // A colour this app can't read, such as a named one, is shown as none and kept as it is.
        color = document["Color"]?.string.flatMap(PlaysetColor.init(dotNetText:))
        switch document["Usage"] {
        case nil, .null?: usage = PlaysetUsage(rawValue: 0)
        case let value?:
            guard let raw = value.integer(as: Int32.self) else { throw ShapeError(field: "Usage") }
            usage = PlaysetUsage(rawValue: raw)
        }
    }

    private static func loadingScreenModSettings(_ value: NewtonsoftJSON?) throws(ShapeError) -> LoadingScreenModSettings? {
        guard let value, !value.isNull else { return nil }
        guard case .object = value else { throw ShapeError(field: "LsmSettings") }
        return LoadingScreenModSettings(
            loadEnabled: try bool(value["LoadEnabled"], field: "LsmSettings LoadEnabled") ?? true,
            loadUsed: try bool(value["LoadUsed"], field: "LsmSettings LoadUsed") ?? true,
            skipFile: try string(value["SkipFile"], field: "LsmSettings SkipFile"),
            useSkipFile: try bool(value["UseSkipFile"], field: "LsmSettings UseSkipFile") ?? false
        )
    }

    private static func entries(_ value: NewtonsoftJSON?, field: String) throws(ShapeError) -> [Entry] {
        try array(value, field: field).map { (entry) throws(ShapeError) in
            guard case .object = entry else { throw ShapeError(field: field) }
            let workshopID: UInt64?
            switch entry["SteamId"] {
            case nil, .null?: workshopID = nil
            case let value?:
                guard let id = value.integer(as: UInt64.self) else { throw ShapeError(field: "\(field) SteamId") }
                workshopID = id == 0 ? nil : id
            }
            return Entry(
                relativePath: try string(entry["RelativePath"], field: "\(field) RelativePath") ?? "",
                workshopID: workshopID,
                isEnabled: try bool(entry["Enabled"], field: "\(field) Enabled") ?? false
            )
        }
    }

    private static func launchOptions(_ value: NewtonsoftJSON?) throws(ShapeError) -> LaunchOptions {
        var options = LaunchOptions()
        guard let value, !value.isNull else { return options }
        guard case .object = value else { throw ShapeError(field: "LaunchSettings") }
        func flag(_ key: String) throws(ShapeError) -> Bool {
            try bool(value[key], field: "LaunchSettings \(key)") ?? false
        }
        options.useCitiesExe = try flag("UseCitiesExe")
        options.debugMono = try flag("DebugMono")
        options.unityProfiler = try flag("UnityProfiler")
        options.noWorkshop = try flag("NoWorkshop")
        options.resetAssets = try flag("ResetAssets")
        options.noAssets = try flag("NoAssets")
        options.noMods = try flag("NoMods")
        options.leftHandTraffic = try flag("LHT")
        options.developerUI = try flag("DevUi")
        options.newAsset = try flag("NewAsset")
        options.loadAsset = try flag("LoadAsset")
        options.startNewGame = try flag("StartNewGame")
        options.loadSaveGame = try flag("LoadSaveGame")
        options.saveToLoad = try string(value["SaveToLoad"], field: "LaunchSettings SaveToLoad")
        options.mapToLoad = try string(value["MapToLoad"], field: "LaunchSettings MapToLoad")
        options.customArguments = try string(value["CustomArgs"], field: "LaunchSettings CustomArgs") ?? ""
        return options
    }

    private static func array(_ value: NewtonsoftJSON?, field: String) throws(ShapeError) -> [NewtonsoftJSON] {
        switch value {
        case nil, .null?: return []
        case .array(let elements)?: return elements
        default: throw ShapeError(field: field)
        }
    }

    private static func bool(_ value: NewtonsoftJSON?, field: String) throws(ShapeError) -> Bool? {
        switch value {
        case nil, .null?: return nil
        case .bool(let flag)?: return flag
        default: throw ShapeError(field: field)
        }
    }

    private static func string(_ value: NewtonsoftJSON?, field: String) throws(ShapeError) -> String? {
        switch value {
        case nil, .null?: return nil
        case .string(let lexeme)?: return lexeme.decoded
        default: throw ShapeError(field: field)
        }
    }
}

/// A .NET `DateTime` as Newtonsoft writes it in ISO 8601: `2026-09-28T18:16:24.326073-07:00`,
/// with `Z`, or with no offset for local time.
struct DotNetDate {
    var date: Date
    var isMinValue: Bool

    init?(_ text: String) {
        guard let match = text.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,7}))?(Z|[+-]\d{2}:\d{2})?/) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        let offset = match.output.8.map(String.init)
        if let offset, offset != "Z" {
            let sign = offset.hasPrefix("-") ? -1 : 1
            let parts = offset.dropFirst().split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, let zone = TimeZone(secondsFromGMT: sign * (parts[0] * 3600 + parts[1] * 60)) else { return nil }
            calendar.timeZone = zone
        } else if offset == "Z" {
            calendar.timeZone = .gmt
        }
        let components = DateComponents(
            year: Int(match.output.1), month: Int(match.output.2), day: Int(match.output.3),
            hour: Int(match.output.4), minute: Int(match.output.5), second: Int(match.output.6)
        )
        guard let whole = calendar.date(from: components) else { return nil }
        let fraction = match.output.7.map { Double("0.\($0)") ?? 0 } ?? 0
        date = whole.addingTimeInterval(fraction)
        isMinValue = components.year == 1 && components.month == 1 && components.day == 1
            && components.hour == 0 && components.minute == 0 && components.second == 0 && fraction == 0
    }
}
