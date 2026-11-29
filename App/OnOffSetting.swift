import Foundation

/// An on/off setting kept in `UserDefaults.standard` under ``key``, the key `@AppStorage`
/// binds to in Settings. Each conforming type is one setting, which reads as ``defaultValue``
/// until a value is stored.
protocol OnOffSetting {
    /// The `UserDefaults` key the setting is stored under.
    static var key: String { get }
    /// What the setting reads as while nothing is stored: off, unless the setting says.
    static var defaultValue: Bool { get }
}

extension OnOffSetting {
    static var defaultValue: Bool { false }

    static var isOn: Bool {
        get { isStored ? UserDefaults.standard.bool(forKey: key) : defaultValue }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Whether a value is stored, so a first start can tell its own default from the player's choice.
    static var isStored: Bool {
        UserDefaults.standard.object(forKey: key) != nil
    }
}
