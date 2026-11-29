import SkyveCore
import SwiftUI

struct MainWindow: View {
    let model: AppModel
    @Environment(AppRouter.self) private var router
    @Environment(LibraryTables.self) private var tables

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            detail
                .overlay {
                    // After the section in the view tree, so its items follow the section's.
                    Color.clear
                        .allowsHitTesting(false)
                        .toolbar { windowToolbar }
                }
        }
        .routerAlerts()
        .environment(\.showPackage, ShowPackageAction(model: model, tables: tables, router: router))
        .firstRunSheet(model: model)
        .whatsNewAfterUpdate()
    }

    /// The window's own items: the **Read-only mode** indicator by the title, and Launch Game,
    /// the one prominent action, alone on the trailing edge in every section. A section puts its
    /// own actions in `.secondaryAction`, the centre of the toolbar, or a picker in
    /// `.principal`, so they never come between the title and Launch Game.
    @ToolbarContentBuilder private var windowToolbar: some ToolbarContent {
        if let reason = model.coexistence?.readOnlyReason {
            ToolbarItem(placement: .navigation) {
                ReadOnlyIndicator(reason: reason)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarItem(placement: .primaryAction) {
            LaunchButton(isGameRunning: model.coexistence?.processes.isGameRunning ?? false)
                .labelStyle(.titleAndIcon)
                .buttonStyle(.glassProminent)
        }
    }

    private var sidebar: some View {
        @Bindable var router = router
        return List(SidebarSection.allCases, selection: $router.section) { section in
            Label(section.rawValue, systemImage: section.systemImage)
        }
    }

    @ViewBuilder private var detail: some View {
        switch router.section ?? .dashboard {
        case .dashboard: DashboardView(model: model)
        case .mods: ModsView(model: model)
        case .assets: AssetsView(model: model)
        case .playsets: PlaysetsView(model: model)
        case .compatibility: CompatibilityView(model: model.compatibility)
        case .workshopUpdates: WorkshopUpdatesView(model: model)
        case .dlcs: DLCsView(model: model)
        case .utilities: UtilitiesView(model: model)
        case .troubleshooting: TroubleshootingView(model: model)
        case .cupertino: CupertinoView(model: model)
        case .logs: LogsView(model: model)
        }
    }
}
