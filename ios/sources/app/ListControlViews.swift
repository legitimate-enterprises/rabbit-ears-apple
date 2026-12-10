import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// What a list's controls need beyond the model: the genres or channels to pick from, and how many
/// rows its filters keep, for the sheet's Show button.
struct ListSpec {
    let list: LibraryList
    var choices: [ListChoice] = []
    var shown: Int
}

/// A library screen's view tabs and its list's controls. On a phone, Sort and Filter sit at the end of
/// the tabs' line, each opening a sheet; at regular width the filters lie inline on a line of their own,
/// Sort at its end. `spec` is nil where the order is the content.
struct ControlledTabs<Option: Hashable>: View {
    @Environment(\.horizontalSizeClass) private var size
    let options: [Option]
    let title: (Option) -> String
    @Binding var selection: Option
    let spec: ListSpec?

    var body: some View {
        if size == .regular {
            ViewTabs(options: options, title: title, selection: $selection)
            if let spec { InlineFilters(spec: spec) }
        } else {
            HStack(spacing: 6) {
                ViewTabs(options: options, title: title, selection: $selection)
                Spacer(minLength: 0)
                if let spec { PhoneControls(spec: spec) }
            }
        }
    }
}

/// The Sort and Filter icons, Filter badged with how many filters are on.
private struct PhoneControls: View {
    @Environment(AppModel.self) private var app
    let spec: ListSpec
    @State private var sorting = false
    @State private var filtering = false

    var body: some View {
        let on = app.filters(spec.list).count
        HStack(spacing: 6) {
            if !spec.list.sorts.isEmpty {
                Button {
                    sorting = true
                } label: {
                    RoundIcon(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Sort: \(app.sort(spec.list).title)")
            }
            Button {
                filtering = true
            } label: {
                RoundIcon(systemName: "line.3.horizontal.decrease")
                    .overlay(alignment: .topTrailing) { if on > 0 { CountBadge(count: on).offset(x: 2, y: -2) } }
            }
            .accessibilityLabel("Filter")
            .accessibilityValue(on > 0 ? "\(on) on" : "None")
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $sorting) { SortSheet(list: spec.list) }
        .sheet(isPresented: $filtering) { FilterSheet(spec: spec) }
    }
}

private struct RoundIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName).font(.system(size: 17, weight: .semibold))
            .frame(width: 44, height: 44).background(.white.opacity(0.08), in: .circle).contentShape(.circle)
    }
}

struct CountBadge: View {
    let count: Int

    var body: some View {
        Text("\(count)").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ground)
            .frame(minWidth: 18, minHeight: 18).background(Theme.amber, in: .capsule)
    }
}

/// A low-radius tag with a checkbox glyph, amber-checked while on.
struct CheckTagStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            CheckTag(on: configuration.isOn) { configuration.label }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}

struct CheckTag<Label: View>: View {
    let on: Bool
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: on ? "checkmark.square.fill" : "square")
                .foregroundStyle(on ? Theme.ground : Theme.secondary, on ? Theme.amber : Theme.secondary)
            label
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(on ? Theme.primary : Theme.synopsis)
        .padding(.leading, 10).padding(.trailing, 13).frame(minHeight: 44)
        .background(on ? Theme.amber.opacity(0.1) : .white.opacity(0.06), in: .rect(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Theme.amber.opacity(0.55) : Theme.border))
        .contentShape(.rect)
    }
}

/// The toggles `list` offers the active profile, each a check tag.
private struct CheckTags: View {
    @Environment(AppModel.self) private var app
    let list: LibraryList

    var body: some View {
        let filters = app.filtersBinding(list)
        ForEach(app.filtersOffered(list), id: \.self) { filter in
            Toggle(filter.rawValue, isOn: filters.isOn(filter)).toggleStyle(CheckTagStyle())
        }
    }
}

/// The Filter sheet: what to show, the genre or channel a level down, and how many that leaves.
private struct FilterSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let spec: ListSpec

    var body: some View {
        let filters = app.filtersBinding(spec.list)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("SHOW").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                    Flow(spacing: 8) { CheckTags(list: spec.list) }
                    if let pick = spec.list.pick, !spec.choices.isEmpty {
                        NavigationLink {
                            ChoiceList(pick: pick, choices: spec.choices, selection: filters.pick)
                        } label: {
                            HStack {
                                Text(pick.rawValue)
                                Spacer()
                                Text(spec.choices.first { $0.id == filters.wrappedValue.pick }?.name ?? "Any")
                                    .foregroundStyle(Theme.secondary)
                                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                            }
                            .font(.system(size: 16)).frame(minHeight: 46).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    if app.offersAudience(spec.list) {
                        NavigationLink {
                            AudienceList(selection: filters.audience)
                        } label: {
                            HStack {
                                Text(ListFor.title)
                                Spacer()
                                Text(ListFor.name(filters.wrappedValue.audience)).foregroundStyle(Theme.secondary)
                                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                            }
                            .font(.system(size: 16)).frame(minHeight: 46).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    Button(showLabel) { dismiss() }.buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 50))
                        .padding(.top, 4)
                }
                .padding(18)
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !filters.wrappedValue.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { Button("Clear") { filters.wrappedValue = .init() } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var showLabel: String {
        "Show \(spec.shown.formatted()) \(spec.shown == 1 ? spec.list.noun : spec.list.noun + "s")"
    }
}

/// The Genre or Channel level: Any, then each choice, the picked one checked.
private struct ChoiceList: View {
    @Environment(\.dismiss) private var dismiss
    let pick: ListPick
    let choices: [ListChoice]
    @Binding var selection: UID?

    var body: some View {
        List {
            row(pick.any, nil)
            ForEach(choices) { row($0.name, $0.id) }
        }
        .navigationTitle(pick.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ name: String, _ id: UID?) -> some View {
        Button {
            selection = id
            dismiss()
        } label: {
            HStack {
                Text(name).foregroundStyle(Theme.primary)
                Spacer()
                if selection == id { Image(systemName: "checkmark").foregroundStyle(Theme.amber) }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(selection == id ? .isSelected : [])
    }
}

private struct SortSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let list: LibraryList

    var body: some View {
        let (sort, reversed) = (app.sort(list), app.reversed(list))
        NavigationStack {
            List(list.sorts, id: \.self) { option in
                let selected = sort == option
                let ascending = option.ascending != (selected && reversed)
                Button {
                    app.chooseSort(option, for: list)
                    dismiss()
                } label: {
                    HStack {
                        Text(option.title).foregroundStyle(Theme.primary)
                        Spacer()
                        if selected {
                            Image(systemName: ascending ? "arrow.up" : "arrow.down").foregroundStyle(Theme.amber)
                        }
                    }
                    .contentShape(.rect)
                }
                .accessibilityLabel(
                    selected ? "\(option.title), \(ascending ? "ascending" : "descending")" : option.title
                )
                .accessibilityHint(selected ? "Reverses the order" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            .navigationTitle("Sort by")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

/// At regular width: the check tags, the Genre or Channel tag, the For tag, Clear, and Sort at the end. Too narrow
/// for that, every filter folds into a Filter menu beside a Sort icon.
private struct InlineFilters: View {
    @Environment(AppModel.self) private var app
    let spec: ListSpec

    var body: some View {
        let filters = app.filtersBinding(spec.list)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                CheckTags(list: spec.list)
                pickMenu(filters)
                AudienceTag(spec: spec)
                if !filters.wrappedValue.isEmpty { Button("Clear") { filters.wrappedValue = .init() } }
                Spacer(minLength: 12)
                sortMenu(label: true)
            }
            HStack(spacing: 8) {
                FilterMenu(spec: spec)
                if !filters.wrappedValue.isEmpty { Button("Clear") { filters.wrappedValue = .init() } }
                Spacer(minLength: 12)
                sortMenu(label: false)
            }
        }
        .tint(Theme.amber)
    }

    @ViewBuilder
    private func pickMenu(_ filters: Binding<ListFilters>) -> some View {
        if let pick = spec.list.pick, !spec.choices.isEmpty {
            let name = spec.choices.first { $0.id == filters.wrappedValue.pick }?.name
            Menu {
                Picker(pick.rawValue, selection: filters.pick) {
                    Text(pick.any).tag(UID?.none)
                    ForEach(spec.choices) { Text($0.name).tag(Optional($0.id)) }
                }
                .pickerStyle(.inline)
            } label: {
                CheckTag(on: name != nil) {
                    Text(pick.label(name))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func sortMenu(label: Bool) -> some View {
        if !spec.list.sorts.isEmpty {
            let sort = app.sortBinding(spec.list)
            Menu {
                Picker("Sort by", selection: sort) {
                    ForEach(spec.list.sorts, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.inline)
                Toggle("Reverse order", isOn: app.reversedBinding(spec.list))
            } label: {
                if label {
                    Label("Sort: \(sort.wrappedValue.title)", systemImage: "arrow.up.arrow.down").fixedSize()
                } else {
                    Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
                }
            }
            .accessibilityLabel("Sort: \(sort.wrappedValue.title)")
        }
    }
}

/// Every filter in one menu, as a folded line holds them: the toggles, the genre or channel a level
/// down, and Clear all while anything is on.
private struct FilterMenu: View {
    @Environment(AppModel.self) private var app
    let spec: ListSpec

    var body: some View {
        let filters = app.filtersBinding(spec.list)
        Menu {
            ForEach(app.filtersOffered(spec.list), id: \.self) { Toggle($0.rawValue, isOn: filters.isOn($0)) }
            if let pick = spec.list.pick, !spec.choices.isEmpty {
                Picker(pick.rawValue, selection: filters.pick) {
                    Text(pick.any).tag(UID?.none)
                    ForEach(spec.choices) { Text($0.name).tag(Optional($0.id)) }
                }
                .pickerStyle(.menu)
            }
            if app.offersAudience(spec.list) {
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
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease")
                Text("Filter")
                if !filters.wrappedValue.isEmpty { CountBadge(count: filters.wrappedValue.count) }
            }
            .frame(minHeight: 44)
        }
        .accessibilityValue(filters.wrappedValue.isEmpty ? "None" : "\(filters.wrappedValue.count) on")
    }
}
