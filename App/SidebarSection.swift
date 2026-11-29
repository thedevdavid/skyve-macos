/// The sections in the main window's sidebar.
enum SidebarSection: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case mods = "Mods"
    case assets = "Assets"
    case playsets = "Playsets"
    case compatibility = "Compatibility"
    case workshopUpdates = "Workshop updates"
    case dlcs = "DLCs"
    case utilities = "Utilities"
    case troubleshooting = "Troubleshooting"
    case cupertino = "Cupertino"
    case logs = "Logs"

    var id: Self { self }

    var systemImage: String {
        switch self {
        case .dashboard: "gauge.with.dots.needle.33percent"
        case .mods: "puzzlepiece.extension"
        case .assets: "cube"
        case .playsets: "list.bullet.rectangle"
        case .compatibility: "checkmark.shield"
        case .workshopUpdates: "arrow.down.circle"
        case .dlcs: "shippingbox"
        case .utilities: "hammer"
        case .troubleshooting: "stethoscope"
        case .cupertino: "wrench.and.screwdriver"
        case .logs: "doc.text.magnifyingglass"
        }
    }
}
