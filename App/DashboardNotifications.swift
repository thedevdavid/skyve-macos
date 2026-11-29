import SkyveCore
import SwiftUI

/// The dashboard's notification centre as a form section, with "Mark All Read" under it.
struct DashboardNotifications: View {
    let centre: NotificationCentre
    let library: Library?

    var body: some View {
        let unread = centre.unread
        Section {
            if unread.isEmpty {
                Text("No notifications")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(unread, id: \.self) { notification in
                    NotificationRow(notification: notification, library: library)
                }
            }
        } header: {
            Text("Notifications")
        } footer: {
            if !unread.isEmpty {
                HStack {
                    Spacer()
                    Button("Mark All Read") { centre.markAllRead() }
                }
            }
        }
    }
}

private struct NotificationRow: View {
    let notification: AppNotification
    let library: Library?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        switch notification {
        case .newPackages(let ids):
            packages(ids, title: count(ids.count, "new package") + " since the app last ran", systemImage: "sparkles", isWarning: false)
        case .updatedPackages(let ids):
            packages(ids, title: count(ids.count, "updated package") + " since the app last ran", systemImage: "arrow.triangle.2.circlepath", isWarning: false)
        case .companionModCopies(let ids):
            packages(ids, title: "\(ids.count) copies of Skyve's mod or the Load Order Tool are installed", systemImage: "exclamationmark.triangle.fill", isWarning: true)
            Text("They manage the same files, so keep only Skyve's own mod from the Workshop and remove the others.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .whatsNew(let version):
            LabeledContent {
                Button("What's New") { openWindow(id: WhatsNewSetting.windowID) }
            } label: {
                Label("What's new in \(version)", systemImage: "gift")
                    .foregroundStyle(.tint)
            }
        case .assetCacheMissing:
            LabeledContent {
                EmptyView()
            } label: {
                Label("Skyve's mod hasn't written its asset cache yet", systemImage: "info.circle")
                Text("Skyve's mod writes AssetInfoCache.xml in the Skyve folder while the game runs. Until then, assets show their file names instead of their names. Run the game once with Skyve's mod enabled.")
            }
        }
    }

    /// A warning's symbol shows in its own colours; news shows in the accent colour.
    private func packages(_ ids: [Package.ID], title: String, systemImage: String, isWarning: Bool) -> some View {
        DisclosureGroup {
            ForEach(ids, id: \.self) { id in
                Text(library?.package(id)?.displayName ?? String(describing: id))
            }
        } label: {
            Label(title, systemImage: systemImage)
                .symbolRenderingMode(isWarning ? .multicolor : .monochrome)
                .foregroundStyle(isWarning ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
        }
    }

    private func count(_ count: Int, _ noun: String) -> String {
        count == 1 ? "1 \(noun)" : "\(count) \(noun)s"
    }
}
