import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The line under the view tabs: check tags, the Genre or Channel tag, the For tag, Clear while anything is on, then
/// Sort at the end. As the window narrows, Sort drops its label, then In progress and Favorites fold
/// into a Filter menu and Sort becomes an icon, then every filter folds into Filter.
struct ListBar: View {
    @Environment(AppModel.self) private var app
    let list: LibraryList
    var choices: [ListChoice] = []

    private static var folding: Set<ListFilter> { [.inProgress, .favorites] }

    var body: some View {
        let offered = app.filtersOffered(list)
        let kept = offered.filter { !Self.folding.contains($0) }
        let folded = offered.filter(Self.folding.contains)
        ViewThatFits(in: .horizontal) {
            line(tags: offered, folded: [], pick: true, sort: .labeled)
            line(tags: offered, folded: [], pick: true, sort: .bare)
            line(tags: kept, folded: folded, pick: true, sort: .icon)
            line(tags: [], folded: offered, pick: false, sort: .icon)
        }
        .focusedSceneValue(\.sortList, list)
    }

    private func line(tags: [ListFilter], folded: [ListFilter], pick: Bool, sort: SortLook) -> some View {
        let filters = app.filtersBinding(list)
        return HStack(spacing: 8) {
            ForEach(tags, id: \.self) { CheckTag(title: $0.rawValue, isOn: filters.isOn($0)) }
            if pick {
                PickTag(list: list, choices: choices)
                ForTag(list: list)
            }
            if !folded.isEmpty || !pick { FilterMenu(list: list, only: folded, pick: !pick, choices: choices) }
            if !filters.wrappedValue.isEmpty { Button("Clear") { filters.wrappedValue = .init() }.fixedSize() }
            Spacer(minLength: 12)
            SortMenu(list: list, look: sort)
        }
    }
}

/// A toggle button with a checkbox glyph.
struct CheckTag: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { Label(title, systemImage: isOn ? "checkmark.square.fill" : "square") }
            .toggleStyle(.button)
            .fixedSize()
    }
}

/// The Genre or Channel tag: `Genre`, or `Genre: Comedy` checked, opening the choices.
private struct PickTag: View {
    @Environment(AppModel.self) private var app
    let list: LibraryList
    let choices: [ListChoice]

    var body: some View {
        if let pick = list.pick, !choices.isEmpty {
            let filters = app.filtersBinding(list)
            let name = choices.first { $0.id == filters.wrappedValue.pick }?.name
            Menu {
                Picker(pick.rawValue, selection: filters.pick) {
                    Text(pick.any).tag(UID?.none)
                    ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label(pick.label(name), systemImage: name == nil ? "square" : "checkmark.square.fill")
            }
            .fixedSize()
        }
    }
}

/// The For tag: `For`, or `For: Kids` checked, opening Anyone and each audience.
private struct ForTag: View {
    @Environment(AppModel.self) private var app
    let list: LibraryList

    var body: some View {
        if app.offersAudience(list) {
            let filters = app.filtersBinding(list)
            let audience = filters.wrappedValue.audience
            Menu {
                Picker(ListFor.title, selection: filters.audience) {
                    ForEach(ListFor.options, id: \.self) { Text(ListFor.name($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label(ListFor.label(audience), systemImage: audience == nil ? "square" : "checkmark.square.fill")
            }
            .fixedSize()
        }
    }
}

/// The folded filters: their toggles, the genre or channel a level down when `pick`, and Clear all. Its
/// label counts what is on.
private struct FilterMenu: View {
    @Environment(AppModel.self) private var app
    let list: LibraryList
    let only: [ListFilter]
    let pick: Bool
    let choices: [ListChoice]

    var body: some View {
        let filters = app.filtersBinding(list)
        let on =
            only.filter(filters.wrappedValue.on.contains).count + (pick && filters.wrappedValue.pick != nil ? 1 : 0)
            + (pick && filters.wrappedValue.audience != nil ? 1 : 0)
        Menu {
            ForEach(only, id: \.self) { Toggle($0.rawValue, isOn: filters.isOn($0)) }
            if pick, let kind = list.pick, !choices.isEmpty {
                Picker(kind.rawValue, selection: filters.pick) {
                    Text(kind.any).tag(UID?.none)
                    ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
                }
                .pickerStyle(.menu)
            }
            if pick, app.offersAudience(list) {
                Picker(ListFor.title, selection: filters.audience) {
                    ForEach(ListFor.options, id: \.self) { Text(ListFor.name($0)) }
                }
                .pickerStyle(.menu)
            }
            if !filters.wrappedValue.isEmpty {
                Divider()
                Button("Clear all") { filters.wrappedValue = .init() }
            }
        } label: {
            Label(on > 0 ? "Filter (\(on))" : "Filter", systemImage: "line.3.horizontal.decrease")
        }
        .fixedSize()
        .accessibilityValue(on > 0 ? "\(on) on" : "None")
    }
}

private enum SortLook { case labeled, bare, icon }

private struct SortMenu: View {
    @Environment(AppModel.self) private var app
    let list: LibraryList
    let look: SortLook

    var body: some View {
        if !list.sorts.isEmpty {
            let sort = app.sortBinding(list)
            let picker = Picker("Sort:", selection: sort) {
                ForEach(list.sorts, id: \.self) { Text($0.title) }
            }
            switch look {
            case .labeled: picker.fixedSize()
            case .bare: picker.labelsHidden().fixedSize()
            case .icon:
                Menu {
                    picker.pickerStyle(.inline).labelsHidden()
                    Divider()
                    Toggle("Reverse Order", isOn: app.reversedBinding(list))
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Sort: \(sort.wrappedValue.title)")
            }
        }
    }
}

extension FocusedValues {
    /// The list whose controls the focused window shows, for View > Sort By.
    @Entry var sortList: LibraryList?
}

/// View > Sort By: the list in view's sorts, the current one checked, each on Control-Option-Command and
/// its place in the menu, then Reverse Order.
struct SortCommands: Commands {
    let model: AppModel
    @FocusedValue(\.sortList) private var list

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Menu("Sort By") {
                if let list {
                    ForEach(Array(list.sorts.enumerated()), id: \.element) { index, sort in
                        Toggle(
                            sort.title,
                            isOn: Binding(
                                get: { model.sort(list) == sort }, set: { if $0 { model.setSort(sort, for: list) } })
                        )
                        .keyboardShortcut(
                            KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option, .control])
                    }
                    Divider()
                    Toggle("Reverse Order", isOn: model.reversedBinding(list))
                }
            }
            .disabled(list?.sorts.isEmpty ?? true)
        }
    }
}
