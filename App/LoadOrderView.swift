import SkyveCore
import SwiftUI

/// The **Load order** of the installed **Mods**, with where the **Current playset** breaks it:
/// the subtitle says what the order rests on and how many problems there are, and each mod that
/// breaks it says why in its Problem column. It only reads: Skyve writes the order into
/// `ModConfig.xml`, and this app never does.
///
/// It reads the order when shown, then again whenever the Game-side files, the Skyve folder or
/// the library change.
struct LoadOrderView: View {
    let model: AppModel
    @State private var order: LoadOrder?
    /// The columns' order, widths and which are hidden, kept with the window.
    @SceneStorage("LoadOrderTableColumns") private var columns = TableColumnCustomization<LoadOrderRow>()

    var body: some View {
        Group {
            if let order {
                Table(LoadOrderRow.rows(order), columnCustomization: $columns) {
                    TableColumn("#") { row in
                        Text(row.position, format: .number).monospacedDigit()
                    }
                    .width(min: 30, ideal: 40, max: 50)
                    .customizationID("position")
                    TableColumn("Mod") { row in
                        Label {
                            Text(row.name)
                        } icon: {
                            if row.problem != nil {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .accessibilityLabel("Breaks the load order")
                            }
                        }
                        .labelStyle(.titleAndIcon)
                    }
                    .width(min: 180, ideal: 260)
                    .customizationID("mod")
                    TableColumn("Requires", value: \.requires)
                        .width(min: 120, ideal: 220)
                        .customizationID("requires")
                    TableColumn("Loads after", value: \.loadsAfter)
                        .width(min: 100, ideal: 160)
                        .customizationID("loadsAfter")
                    TableColumn("Skyve's order") { row in
                        Text(row.recorded).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(min: 70, ideal: 100)
                    .customizationID("recorded")
                    TableColumn("Problem") { row in
                        Text(row.problem ?? "")
                            .foregroundStyle(.orange)
                            .help(row.problem ?? "")
                    }
                    .width(min: 160, ideal: 320)
                    .customizationID("problem")
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Mods")
        .navigationSubtitle(order.map(Self.subtitle) ?? "")
        .task(id: model.previewRevision) {
            let fresh = await model.core.loadOrder()
            if fresh != order { order = fresh }
        }
    }

    /// How many mods there are, and what the order rests on: the snapshot, and whether the
    /// **Current playset** breaks it.
    private static func subtitle(_ order: LoadOrder) -> String {
        let check: String = if !order.problems.isEmpty {
            "\(order.problems.count) \(order.problems.count == 1 ? "problem" : "problems") in \(order.playsetName ?? "the current playset")"
        } else if let name = order.playsetName {
            "\(name) breaks nothing"
        } else {
            "No current playset to check"
        }
        let snapshot = order.hasSnapshot ? "" : " · No compatibility snapshot imported, so no mod is known to need another"
        return "Load order of \(order.mods.count) mods · \(check)\(snapshot)"
    }
}

private struct LoadOrderRow: Identifiable {
    let id: Package.ID
    let position: Int
    let name: String
    let requires: String
    let loadsAfter: String
    let recorded: String
    /// How the **Current playset** breaks the order at this mod, if it does.
    let problem: String?

    static func rows(_ order: LoadOrder) -> [LoadOrderRow] {
        let names = Dictionary(order.mods.map { ($0.package, $0.name) }) { first, _ in first }
        let problems = Dictionary(grouping: order.problems, by: \.mod)
        return order.mods.map { entry in
            LoadOrderRow(
                id: entry.package,
                position: entry.position,
                name: entry.name,
                requires: entry.requires.compactMap { names[$0] }.formatted(.list(type: .and)),
                loadsAfter: entry.loadsAfter.compactMap { names[$0] }.formatted(.list(type: .and)),
                recorded: entry.recordedLoadOrder.map(String.init) ?? "—",
                problem: problems[entry.package].map { $0.map { describe($0, names: names) }.joined(separator: "; ") }
            )
        }
    }

    private static func describe(_ problem: LoadOrderProblem, names: [Package.ID: String]) -> String {
        switch problem {
        case .missingRequiredItem(_, let required):
            let state = required.isInstalled ? "which the playset doesn't use" : "which isn't installed"
            return "Needs \(required.displayName), \(state)"
        case .loadsTooEarly(_, let earlier):
            return "Must load after \(names[earlier] ?? "another mod"), but Skyve's last ModConfig.xml loads it first"
        }
    }
}
