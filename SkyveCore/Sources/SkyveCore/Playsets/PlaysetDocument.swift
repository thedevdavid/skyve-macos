import Foundation

/// A playset file's ``NewtonsoftJSON`` tree with the edits Skyve makes to it.
///
/// Every edit changes values in place and appends what is new, so member order, unknown
/// fields and the lexemes of untouched values survive. An edit that sets a value to what the
/// reader already sees changes nothing, so saving it rewrites nothing.
struct PlaysetDocument: Equatable {
    var json: NewtonsoftJSON

    /// The bytes as Skyve writes a playset: Newtonsoft's indented style.
    var bytes: Data { Data(json.indentedBytes) }

    // MARK: New documents

    /// A new playset as Skyve's `Playset` class serialises it, in its member order.
    static func new(
        name: String,
        lastUsed: String,
        mods: [NewtonsoftJSON] = [],
        assets: [NewtonsoftJSON] = [],
        excludedDLCs: [UInt32] = [],
        loadingScreenMod: LoadingScreenModSettings = LoadingScreenModSettings(loadEnabled: true, loadUsed: true, skipFile: nil, useSkipFile: false),
        autoSave: Bool = true
    ) -> PlaysetDocument {
        PlaysetDocument(json: .object([
            member("Name", .string(.escaping(name))),
            member("Temporary", .bool(false)),
            member("Assets", .array(assets)),
            member("Mods", .array(mods)),
            member("ExcludedDLCs", .array(excludedDLCs.map { .number(String($0)) })),
            member("LaunchSettings", defaultLaunchSettings),
            member("LsmSettings", lsmSettings(loadingScreenMod)),
            member("AutoSave", .bool(autoSave)),
            member("IsFavorite", .bool(false)),
            member("Color", .null),
            // Skyve sets it to the moment the playset is made.
            member("LastUsed", .string(.escaping(lastUsed))),
            // `PackageUsage`'s default, as `new Playset()` leaves it.
            member("Usage", .number("0")),
            member("Author", .number("0")),
            member("ProfileId", .number("0")),
            member("UnsavedChanges", .bool(false)),
            member("BannerBytes", .null),
            member("Public", .bool(false)),
        ]))
    }

    /// A playset's Loading Screen Mod settings as Skyve's `LsmSettings` serialises them.
    static func lsmSettings(_ settings: LoadingScreenModSettings) -> NewtonsoftJSON {
        .object([
            member("LoadEnabled", .bool(settings.loadEnabled)),
            member("LoadUsed", .bool(settings.loadUsed)),
            member("SkipFile", settings.skipFile.map { .string(.escaping($0)) } ?? .null),
            member("UseSkipFile", .bool(settings.useSkipFile)),
        ])
    }

    /// A mod entry as Skyve's `Playset.Mod` serialises it.
    static func modEntry(relativePath: String, workshopID: UInt64?, isEnabled: Bool) -> NewtonsoftJSON {
        .object([
            member("Enabled", .bool(isEnabled)),
            member("RelativePath", .string(.escaping(relativePath))),
            member("SteamId", .number(String(workshopID ?? 0))),
        ])
    }

    /// An asset entry as Skyve's `Playset.Asset` serialises it.
    static func assetEntry(relativePath: String, workshopID: UInt64?) -> NewtonsoftJSON {
        .object([
            member("RelativePath", .string(.escaping(relativePath))),
            member("SteamId", .number(String(workshopID ?? 0))),
        ])
    }

    /// Skyve's `LaunchSettings` with every option off, in its member order.
    private static let defaultLaunchSettings = NewtonsoftJSON.object(
        LaunchOptionKey.allCases.map { key in member(key.rawValue, key.isString ? .null : .bool(false)) }
    )

    private static func member(_ key: String, _ value: NewtonsoftJSON) -> NewtonsoftJSON.Member {
        NewtonsoftJSON.Member(key: .escaping(key), value: value)
    }

    // MARK: Top-level values

    mutating func setName(_ name: String) {
        json.setString("Name", to: name)
    }

    mutating func setBool(_ key: String, to value: Bool) {
        json.setBool(key, to: value)
    }

    mutating func setLastUsed(_ text: String) {
        json.setString("LastUsed", to: text)
    }

    /// A local time as Newtonsoft writes a local `DateTime`, such as
    /// `2026-11-26T09:38:12.328765-07:00`: the fraction without trailing zeros, and the zone's
    /// offset. Wine Skyve's clock counts microseconds, so the time is rounded to one.
    static func dotNetLocalTime(_ date: Date, in zone: TimeZone) -> String {
        let microseconds = (date.timeIntervalSince1970 * 1_000_000).rounded()
        let seconds = (microseconds / 1_000_000).rounded(.down)
        let whole = Date(timeIntervalSince1970: seconds)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: whole)
        func pad(_ value: Int?, _ width: Int) -> String {
            let digits = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        var text = "\(pad(parts.year, 4))-\(pad(parts.month, 2))-\(pad(parts.day, 2))T\(pad(parts.hour, 2)):\(pad(parts.minute, 2)):\(pad(parts.second, 2))"
        var fraction = pad(Int(microseconds - seconds * 1_000_000), 6)
        while fraction.hasSuffix("0") { fraction.removeLast() }
        if !fraction.isEmpty { text += ".\(fraction)" }
        let offset = zone.secondsFromGMT(for: whole)
        return text + (offset < 0 ? "-" : "+") + pad(abs(offset) / 3600, 2) + ":" + pad(abs(offset) % 3600 / 60, 2)
    }

    mutating func setColor(_ color: PlaysetColor?) {
        let current = json["Color"]?.string.flatMap(PlaysetColor.init(dotNetText:))
        guard current != color else { return }
        json.setMember("Color", to: color.map { .string(.escaping($0.dotNetText)) } ?? .null)
    }

    /// Sets the Loading Screen Mod settings unless the reader already sees them, changing only
    /// the members that differ, so unknown members stay where they are. A playset with none
    /// gets Skyve's whole `LsmSettings`.
    mutating func setLoadingScreenModSettings(_ settings: LoadingScreenModSettings) {
        let current = (try? PlaysetFields(json))?.loadingScreenModSettings
        guard current != settings else { return }
        guard var lsm = json["LsmSettings"], case .object = lsm else {
            json.setMember("LsmSettings", to: Self.lsmSettings(settings))
            return
        }
        if current?.loadEnabled != settings.loadEnabled { lsm.setMember("LoadEnabled", to: .bool(settings.loadEnabled)) }
        if current?.loadUsed != settings.loadUsed { lsm.setMember("LoadUsed", to: .bool(settings.loadUsed)) }
        if current?.skipFile != settings.skipFile { lsm.setMember("SkipFile", to: settings.skipFile.map { .string(.escaping($0)) } ?? .null) }
        if current?.useSkipFile != settings.useSkipFile { lsm.setMember("UseSkipFile", to: .bool(settings.useSkipFile)) }
        json.setMember("LsmSettings", to: lsm)
    }

    mutating func setUsage(_ usage: PlaysetUsage) {
        guard (json["Usage"]?.integer(as: Int32.self) ?? 0) != usage.rawValue else { return }
        json.setMember("Usage", to: .number(String(usage.rawValue)))
    }

    mutating func setLaunchOptions(_ options: LaunchOptions) {
        guard var settings = json["LaunchSettings"], case .object = settings else {
            // With no settings the reader sees every option off.
            guard options != LaunchOptions() else { return }
            var settings = Self.defaultLaunchSettings
            Self.write(options, into: &settings)
            json.setMember("LaunchSettings", to: settings)
            return
        }
        Self.write(options, into: &settings)
        json.setMember("LaunchSettings", to: settings)
    }

    private static func write(_ options: LaunchOptions, into settings: inout NewtonsoftJSON) {
        for key in LaunchOptionKey.allCases {
            switch key.value(in: options) {
            case .flag(let flag): settings.setBool(key.rawValue, to: flag)
            case .text(let text): settings.setString(key.rawValue, to: text, emptyMeansNone: key == .customArgs)
            }
        }
    }

    // MARK: DLCs

    mutating func setDLC(_ id: UInt32, excluded: Bool) {
        var ids = json["ExcludedDLCs"]?.array ?? []
        let isExcluded = ids.contains { $0.integer(as: UInt32.self) == id }
        guard isExcluded != excluded else { return }
        if excluded {
            ids.append(.number(String(id)))
        } else {
            ids.removeAll { $0.integer(as: UInt32.self) == id }
        }
        json.setMember("ExcludedDLCs", to: .array(ids))
    }

    // MARK: Entries

    /// The `Mods` or `Assets` entries.
    func entries(_ list: EntryList) -> [NewtonsoftJSON] {
        json[list.rawValue]?.array ?? []
    }

    /// Adds an entry after the last one whose path comes before its own in Skyve's order, so a
    /// list Skyve gathered stays in its order.
    static func inserting(_ entry: NewtonsoftJSON, into entries: [NewtonsoftJSON]) -> [NewtonsoftJSON] {
        let path = entry["RelativePath"]?.string ?? ""
        var entries = entries
        let index = entries.lastIndex { GamePathComparison.skyveOrder($0["RelativePath"]?.string ?? "", path) }.map { $0 + 1 } ?? 0
        entries.insert(entry, at: index)
        return entries
    }

    mutating func setEntries(_ list: EntryList, _ entries: [NewtonsoftJSON]) {
        guard self.entries(list) != entries else { return }
        json.setMember(list.rawValue, to: .array(entries))
    }

    /// Sets a mod entry's `Enabled` flag in place.
    static func settingEnabled(_ entry: NewtonsoftJSON, to enabled: Bool) -> NewtonsoftJSON {
        var entry = entry
        if (entry["Enabled"]?.bool ?? false) != enabled {
            entry.setMember("Enabled", to: .bool(enabled), insertingFirst: true)
        }
        return entry
    }

    enum EntryList: String {
        case mods = "Mods"
        case assets = "Assets"
    }
}

/// The members of Skyve's `LaunchSettings`, in the order it writes them.
private enum LaunchOptionKey: String, CaseIterable {
    case useCitiesExe = "UseCitiesExe"
    case debugMono = "DebugMono"
    case unityProfiler = "UnityProfiler"
    case noWorkshop = "NoWorkshop"
    case resetAssets = "ResetAssets"
    case noAssets = "NoAssets"
    case noMods = "NoMods"
    case leftHandTraffic = "LHT"
    case saveToLoad = "SaveToLoad"
    case loadSaveGame = "LoadSaveGame"
    case developerUI = "DevUi"
    case mapToLoad = "MapToLoad"
    case startNewGame = "StartNewGame"
    case customArgs = "CustomArgs"
    case newAsset = "NewAsset"
    case loadAsset = "LoadAsset"

    enum Value {
        case flag(Bool)
        case text(String?)
    }

    var isString: Bool {
        switch self {
        case .saveToLoad, .mapToLoad, .customArgs: true
        default: false
        }
    }

    func value(in options: LaunchOptions) -> Value {
        switch self {
        case .useCitiesExe: .flag(options.useCitiesExe)
        case .debugMono: .flag(options.debugMono)
        case .unityProfiler: .flag(options.unityProfiler)
        case .noWorkshop: .flag(options.noWorkshop)
        case .resetAssets: .flag(options.resetAssets)
        case .noAssets: .flag(options.noAssets)
        case .noMods: .flag(options.noMods)
        case .leftHandTraffic: .flag(options.leftHandTraffic)
        case .saveToLoad: .text(options.saveToLoad)
        case .loadSaveGame: .flag(options.loadSaveGame)
        case .developerUI: .flag(options.developerUI)
        case .mapToLoad: .text(options.mapToLoad)
        case .startNewGame: .flag(options.startNewGame)
        case .customArgs: .text(options.customArguments)
        case .newAsset: .flag(options.newAsset)
        case .loadAsset: .flag(options.loadAsset)
        }
    }
}

// MARK: - Setting values in the tree

extension NewtonsoftJSON {
    /// Replaces the value of the member named `key` in place, or adds the member: at the end,
    /// or first with `insertingFirst`. Only objects have members.
    mutating func setMember(_ key: String, to value: NewtonsoftJSON, insertingFirst: Bool = false) {
        guard case .object(var members) = self else { return }
        if let index = members.firstIndex(where: { $0.key.decoded == key }) {
            members[index].value = value
        } else if insertingFirst {
            members.insert(Member(key: .escaping(key), value: value), at: 0)
        } else {
            members.append(Member(key: .escaping(key), value: value))
        }
        self = .object(members)
    }

    /// Sets a flag unless the reader already sees that value, a missing flag reading as `false`.
    mutating func setBool(_ key: String, to value: Bool) {
        guard (self[key]?.bool ?? false) != value else { return }
        setMember(key, to: .bool(value))
    }

    /// Sets a string unless the reader already sees that value. `nil` is written as `null`;
    /// with `emptyMeansNone`, an empty string and `null` read the same.
    mutating func setString(_ key: String, to value: String?, emptyMeansNone: Bool = false) {
        func normalised(_ text: String?) -> String? {
            emptyMeansNone && text == "" ? nil : text
        }
        guard normalised(self[key]?.string) != normalised(value) else { return }
        setMember(key, to: value.map { .string(.escaping($0)) } ?? .null)
    }
}

extension NewtonsoftJSON.Lexeme {
    /// A string escaped as Newtonsoft's default `StringEscapeHandling` writes it: `"` and `\`,
    /// the control characters, and U+0085, U+2028 and U+2029. Other characters are written as
    /// they are.
    static func escaping(_ text: String) -> NewtonsoftJSON.Lexeme {
        var raw = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": raw += "\\\""
            case "\\": raw += "\\\\"
            case "\n": raw += "\\n"
            case "\r": raw += "\\r"
            case "\t": raw += "\\t"
            case "\u{08}": raw += "\\b"
            case "\u{0C}": raw += "\\f"
            case "\u{85}", "\u{2028}", "\u{2029}":
                raw += "\\u" + String(format: "%04x", scalar.value)
            case _ where scalar.value < 0x20:
                raw += "\\u" + String(format: "%04x", scalar.value)
            default:
                raw.unicodeScalars.append(scalar)
            }
        }
        return NewtonsoftJSON.Lexeme(raw: raw)
    }
}
