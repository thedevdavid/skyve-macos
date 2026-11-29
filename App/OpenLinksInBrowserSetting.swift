import Foundation

/// Skyve's OpenLinksInBrowser setting, off by default as in Skyve: on, a Workshop page opens
/// in the web browser instead of in Steam.
enum OpenLinksInBrowserSetting: OnOffSetting {
    /// The `UserDefaults` key Settings stores it under.
    static let key = "OpenLinksInBrowser"
}
