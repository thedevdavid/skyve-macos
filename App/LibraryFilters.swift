import SkyveCore
import SwiftUI

/// The filters the Mods and Assets tables share, as Skyve's: included, enabled, source (which
/// tells Workshop from local), subscription, **Compatibility report** severity, author, the
/// updated and subscribed dates, and "in playset".
struct LibraryFilter: Equatable {
    var included: Bool?
    /// Applies only while **Included** and **Enabled** are kept apart, and only to **Mods**.
    var enabled: Bool?
    var source: PackageSource?
    var subscription: SubscriptionFilter = .any
    var severity: SeverityFilter = .any
    /// The authors' Steam user ids; empty for any author.
    var authors: Set<UInt64> = []
    /// When Steam last updated the item. A local row has no date.
    var updated = DateRange()
    /// When the row's files were last written, Skyve's "Date Subscribed".
    var subscribed = DateRange()
    /// Shows only what this **Playset** includes.
    var playsetName: String?
    var requiredOnly = false

    var hasFilters: Bool { self != LibraryFilter() }

    func matches(_ row: some LibraryRow, in context: LibraryFilterContext) -> Bool {
        if let included, row.isIncluded != included { return false }
        // An excluded mod has no stored flag, so it counts as disabled.
        if let enabled, context.keepsEnabledApart, let flag = row.enabledFlag, flag != enabled { return false }
        if let source, row.source != source { return false }
        if requiredOnly, !row.isRequired { return false }
        if !severity.matches(row.severity) { return false }
        if !authors.isEmpty, !(row.author.map { authors.contains($0.userID) } ?? false) { return false }
        if !updated.matches(row.updated) || !subscribed.matches(row.localTime) { return false }
        if playsetName != nil, let playset = context.playset, !row.isRequired, !row.isIncluded(in: playset) { return false }
        switch subscription {
        case .any: return true
        case .subscribed: return row.subscription == .subscribed
        case .notSubscribed: return row.subscription == .notSubscribed
        }
    }
}

/// What ``LibraryFilter`` needs beyond the rows.
struct LibraryFilterContext: Equatable {
    /// The playset the "in playset" filter names, or `nil` when it names none, or one that is
    /// gone, which then filters nothing.
    var playset: PlaysetMembership?
    var keepsEnabledApart = false
}

enum SubscriptionFilter: CaseIterable, Hashable {
    case any, subscribed, notSubscribed

    var name: String {
        switch self {
        case .any: "Any"
        case .subscribed: "Subscribed"
        case .notSubscribed: "Not subscribed"
        }
    }
}

/// The **Compatibility report** filter, as the severity column shows it: a package outside
/// the report's scope has no issues, and, as in Skyve, an info note isn't an issue.
enum SeverityFilter: Hashable {
    case any, anyIssue, noIssues
    case exactly(CompatibilitySeverity)

    func matches(_ severity: CompatibilitySeverity?) -> Bool {
        switch self {
        case .any: true
        case .anyIssue: severity.map { $0 > .info } ?? false
        case .noIssues: severity.map { $0 <= .info } ?? true
        case .exactly(let wanted): severity == wanted
        }
    }
}

/// A range of days with either end open, both ends included. A row with no date counts as
/// older than any date, as in Skyve: it is never after a date, and always before one.
struct DateRange: Equatable {
    /// The first day in the range.
    var after: Date?
    /// The last day in the range.
    var before: Date?

    func matches(_ date: Date?) -> Bool {
        let date = date ?? .distantPast
        let calendar = Calendar.current
        if let after, date < calendar.startOfDay(for: after) { return false }
        if let before, let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: before)), date >= end { return false }
        return true
    }
}

/// The toolbar's Filter button and its popover of every filter.
struct LibraryFilterButton<Row: LibraryRow>: View {
    @Bindable var list: RowList<Row>
    let playsetNames: [String]
    /// The Enabled filter is offered on the Mods table while **Enabled** is kept apart.
    let offersEnabled: Bool
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label("Filter", systemImage: list.filter.hasFilters
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease.circle")
        }
        .help("Filter by inclusion, source, compatibility, author, dates and playset")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            LibraryFilterForm(filter: $list.filter, authors: list.authors, playsetNames: playsetNames, offersEnabled: offersEnabled)
        }
        // A filter with no control left, such as Enabled in simple mode or a playset that is
        // gone, is cleared, so nothing filters unseen.
        .task(id: HiddenFilterInputs(offersEnabled: offersEnabled, playsetNames: playsetNames)) {
            if !offersEnabled, list.filter.enabled != nil { list.filter.enabled = nil }
            if let name = list.filter.playsetName, !playsetNames.contains(name) { list.filter.playsetName = nil }
        }
    }

    private struct HiddenFilterInputs: Equatable {
        let offersEnabled: Bool
        let playsetNames: [String]
    }
}

private struct LibraryFilterForm: View {
    @Binding var filter: LibraryFilter
    let authors: [WorkshopAuthor]
    let playsetNames: [String]
    let offersEnabled: Bool

    var body: some View {
        Form {
            Picker("Included", selection: $filter.included) {
                Text("Any").tag(Bool?.none)
                Text("Included").tag(Bool?.some(true))
                Text("Excluded").tag(Bool?.some(false))
            }
            if offersEnabled {
                Picker("Enabled", selection: $filter.enabled) {
                    Text("Any").tag(Bool?.none)
                    Text("Enabled").tag(Bool?.some(true))
                    Text("Disabled").tag(Bool?.some(false))
                }
            }
            Picker("Source", selection: $filter.source) {
                Text("Any").tag(PackageSource?.none)
                ForEach(PackageSource.allCases, id: \.self) { source in
                    Text(source.name).tag(Optional(source))
                }
            }
            Picker("Subscription", selection: $filter.subscription) {
                ForEach(SubscriptionFilter.allCases, id: \.self) { option in
                    Text(option.name).tag(option)
                }
            }
            Picker("Compatibility", selection: $filter.severity) {
                Text("Any").tag(SeverityFilter.any)
                Text("Any issue").tag(SeverityFilter.anyIssue)
                Text("No issues").tag(SeverityFilter.noIssues)
                Divider()
                ForEach(CompatibilitySeverity.allCases.reversed(), id: \.self) { severity in
                    Text(severity.description).tag(SeverityFilter.exactly(severity))
                }
            }
            Picker("In playset", selection: $filter.playsetName) {
                Text("Any").tag(String?.none)
                ForEach(playsetNames, id: \.self) { Text($0).tag(Optional($0)) }
            }
            LabeledContent("Author") {
                Menu(authorsTitle) {
                    Button("Any Author") { filter.authors = [] }
                    Divider()
                    ForEach(authors, id: \.userID) { author in
                        Toggle(author.name ?? String(author.userID), isOn: Binding {
                            filter.authors.contains(author.userID)
                        } set: { isOn in
                            if isOn { filter.authors.insert(author.userID) } else { filter.authors.remove(author.userID) }
                        })
                    }
                }
                .disabled(authors.isEmpty)
                .help(authors.isEmpty ? "Authors come from the imported compatibility snapshot" : "")
            }
            DateRangeFields(title: "Updated", range: $filter.updated)
            DateRangeFields(title: "Subscribed", range: $filter.subscribed)
            Toggle("Required only", isOn: $filter.requiredOnly)
            Button("Clear Filters") { filter = LibraryFilter() }
                .disabled(!filter.hasFilters)
        }
        .formStyle(.grouped)
        .frame(width: 340)
    }

    private var authorsTitle: String {
        switch filter.authors.count {
        case 0: "Any"
        case 1: authors.first { filter.authors.contains($0.userID) }.map { $0.name ?? String($0.userID) } ?? "1 author"
        case let count: "\(count) authors"
        }
    }
}

/// An "after" and a "before" date, each switched on by its own checkbox.
private struct DateRangeFields: View {
    let title: String
    @Binding var range: DateRange

    var body: some View {
        Section(title) {
            DateEnd(label: "After", date: $range.after)
            DateEnd(label: "Before", date: $range.before)
        }
    }
}

private struct DateEnd: View {
    let label: String
    @Binding var date: Date?

    var body: some View {
        HStack {
            Toggle(label, isOn: Binding { date != nil } set: { date = $0 ? .now : nil })
            Spacer()
            if let value = date {
                DatePicker(label, selection: Binding { value } set: { date = $0 }, displayedComponents: .date)
                    .labelsHidden()
            }
        }
    }
}
