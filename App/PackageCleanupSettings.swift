import Foundation
import SwiftUI

/// Skyve's two package cleanup settings, kept in the app's own settings under Skyve's names.
/// Both are off at first, as in Skyve.
enum PackageCleanupSetting {
    /// Skyve's DisablePackageCleanup: on, the cleanup after a stub run moves no Workshop folder
    /// to the Trash.
    enum DisablePackageCleanup: OnOffSetting {
        static let key = "DisablePackageCleanup"
    }

    /// Skyve's ForceDownloadAndDeleteAsSoonAsRequested: on, unsubscribing moves the item's
    /// folder to the Trash at once, instead of leaving it for Steam and the cleanup.
    enum ForceDownloadAndDelete: OnOffSetting {
        static let key = "ForceDownloadAndDeleteAsSoonAsRequested"
    }
}

/// The Settings section for ``PackageCleanupSetting``.
struct PackageCleanupSettings: View {
    @AppStorage(PackageCleanupSetting.DisablePackageCleanup.key) private var disablePackageCleanup = false
    @AppStorage(PackageCleanupSetting.ForceDownloadAndDelete.key) private var forceDownloadAndDelete = false

    var body: some View {
        Section("Workshop packages") {
            Toggle(isOn: $disablePackageCleanup) {
                Text("Don't move leftover folders after a cleanup")
                Text("Utilities' Clean Up starts the game briefly so the Companion mod lists the subscribed items. Then the folders of items no longer subscribed move to the Trash, unless this is on, and the subscribed items with no folder download again either way.")
            }
            Toggle(isOn: $forceDownloadAndDelete) {
                Text("Move an item's folder to the Trash when unsubscribing")
                Text("As Skyve's \"download and delete as soon as requested\": the folder goes at once, instead of when Steam or a cleanup removes it. Subscribing always starts the download at once.")
            }
        }
    }
}
