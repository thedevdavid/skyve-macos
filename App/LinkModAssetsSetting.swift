import Foundation

/// Skyve's LinkModAssets setting, on by default as in Skyve: including or excluding a
/// package's **Mod** does the same to the package's **Assets**, and the Assets page hides
/// those assets so they aren't excluded by mistake.
enum LinkModAssetsSetting: OnOffSetting {
    /// The `UserDefaults` key Settings stores it under.
    static let key = "LinkModAssets"
    /// A missing key reads as on, Skyve's default.
    static let defaultValue = true
}
