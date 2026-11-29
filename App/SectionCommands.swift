import SkyveCore
import SwiftUI

/// The menu bar's commands: the View menu's sections, ⌘1 to ⌘9 in sidebar order, and the
/// commands that act on what the section shown holds. A section names the commands it can carry
/// out now with ``SwiftUI/View/sectionCommands(_:)``; the others are disabled. Choosing one asks
/// the router, and the section shown carries it out with ``SwiftUI/View/onSectionCommand(_:)``.
struct SectionCommands: Commands {
    let router: AppRouter
    @FocusedValue(\.sectionCommands) private var available
    @AppStorage("PlaysetListOrder") private var playsetOrder: PlaysetOrder = .lastUsed
    @FocusedBinding(\.compatibilitySortOrder) private var compatibilitySortOrder

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            ForEach(Array(SidebarSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.rawValue) { router.show(section) }
                .keyboardShortcut(Self.shortcut(at: index))
            }
            Divider()
            Button("Refresh") { router.request(.refresh) }
                .keyboardShortcut("r")
                .disabled(!offers(.refresh))
            Picker("Sort Playsets By", selection: $playsetOrder) {
                ForEach(PlaysetOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(!offers(.sortPlaysets))
            Picker("Sort Compatibility Report By", selection: Binding { compatibilitySortOrder ?? .severity } set: { compatibilitySortOrder = $0 }) {
                ForEach(CompatibilitySortOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(compatibilitySortOrder == nil)
            Divider()
        }
        CommandGroup(replacing: .newItem) {
            item("New Playset…", .newPlayset, key: "n")
            item("New Playset from the Game's Files…", .newPlaysetFromGame, key: "n", modifiers: [.command, .option])
            Divider()
            item("Import Playset…", .importPlayset, key: "o")
            item("Import Compatibility Report…", .importReport, key: "o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            item("Duplicate Playset…", .duplicatePlayset, key: "d")
            item("Rename Playset…", .renamePlayset)
            item("Export Playset…", .exportPlayset, key: "e")
            Divider()
            item("Move to Trash…", .moveToTrash, key: .delete)
        }
        CommandMenu("Workshop") {
            item("Download Again", .redownload)
            item("Open Workshop Page", .openWorkshopPage)
            item("Unsubscribe", .unsubscribe)
            item("Take Out of Queue", .takeOutOfQueue)
            Divider()
            item("Subscribe by Workshop ID…", .subscribeByWorkshopID)
        }
    }

    private func offers(_ command: SectionCommand) -> Bool {
        available?.contains(command) == true
    }

    /// A menu item that hands `command` to the section shown, disabled when it can't carry it out.
    private func item(_ title: String, _ command: SectionCommand, key: KeyEquivalent? = nil, modifiers: EventModifiers = .command) -> some View {
        Button(title) { router.request(command) }
            .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: modifiers) })
            .disabled(!offers(command))
    }

    /// ⌘ and the section's place in the sidebar, for the first nine sections.
    private static func shortcut(at index: Int) -> KeyboardShortcut? {
        guard index < 9, let digit = String(index + 1).first else { return nil }
        return KeyboardShortcut(KeyEquivalent(digit), modifiers: .command)
    }
}

/// A menu bar command that acts on what the section shown holds.
enum SectionCommand: Hashable {
    case newPlayset, newPlaysetFromGame, importPlayset, duplicatePlayset, renamePlayset, exportPlayset
    case importReport
    case moveToTrash
    case refresh
    case sortPlaysets
    case redownload, openWorkshopPage, unsubscribe, takeOutOfQueue, subscribeByWorkshopID
}

/// One choice of a menu bar command. Each is new, so choosing the same command again is seen.
struct SectionCommandRequest: Equatable {
    let command: SectionCommand
    let id = UUID() // swiftlint:disable:this unused_declaration - read by the synthesized ==
}

extension FocusedValues {
    /// The commands the section shown can carry out now.
    @Entry var sectionCommands: Set<SectionCommand>?
    /// The **Compatibility report**'s order, while the report is shown.
    @Entry var compatibilitySortOrder: Binding<CompatibilitySortOrder>?
}

extension View {
    /// Names the menu bar commands this section can carry out now.
    func sectionCommands(_ commands: Set<SectionCommand>) -> some View {
        focusedSceneValue(\.sectionCommands, commands)
    }

    /// Carries out each menu bar command chosen while this section is shown.
    func onSectionCommand(_ perform: @escaping (SectionCommand) -> Void) -> some View {
        modifier(SectionCommandReceiver(perform: perform))
    }
}

/// Runs a section's handler for each command the router is handed while it is shown.
private struct SectionCommandReceiver: ViewModifier {
    let perform: (SectionCommand) -> Void
    @Environment(AppRouter.self) private var router

    func body(content: Content) -> some View {
        content.onChange(of: router.commandRequest) { _, request in
            if let request { perform(request.command) }
        }
    }
}

extension PlaysetOrder {
    var title: String {
        switch self {
        case .lastUsed: "Last Used"
        case .name: "Name"
        case .lastEdited: "Last Edited"
        case .created: "Date Created"
        case .usage: "Usage"
        case .color: "Colour"
        }
    }
}
