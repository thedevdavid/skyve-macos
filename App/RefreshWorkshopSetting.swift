import Foundation

/// The playsets whose launch adds `-refreshWorkshop`. Skyve keeps this option outside the
/// playset file, so it is kept here, in the app's own settings, and survives restarts.
enum RefreshWorkshopSetting {
    /// The `UserDefaults` key: the playset names, as their files name them.
    static let key = "RefreshWorkshopPlaysets"

    static var playsets: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func set(_ on: Bool, for playset: String) {
        var names = playsets
        if on { names.insert(playset) } else { names.remove(playset) }
        UserDefaults.standard.set(names.sorted(), forKey: key)
    }
}
