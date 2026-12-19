import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The views a library screen switches between, 24pt above the row below, and at the line's end what
/// `trailing` holds: the count and the list's Filter and Sort.
struct ViewTabs<Option: Hashable, Trailing: View>: View {
    let options: [Option]
    let label: (Option) -> String
    @Binding var selection: Option
    @ViewBuilder var trailing: Trailing

    var body: some View {
        if options.count > 1 || Trailing.self != EmptyView.self {
            HStack(spacing: 4) {
                if options.count > 1 {
                    ForEach(options, id: \.self) { option in
                        let current = selection == option
                        Button(label(option)) { selection = option }
                            .buttonStyle(TabButtonStyle(current: current))
                            .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
                Spacer(minLength: 24)
                HStack(spacing: 16) { trailing }.buttonStyle(ChipStyle())
            }
            // Full width, so Up from anywhere in the row below lands here before the top bar.
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("View")
            .padding(.bottom, -20)
        }
    }
}

extension ViewTabs where Trailing == EmptyView {
    init(options: [Option], label: @escaping (Option) -> String, selection: Binding<Option>) {
        self.init(options: options, label: label, selection: selection) { EmptyView() }
    }
}

/// The count, then two dropdowns: Filter, its label saying what is on, with each toggle, the genre or
/// channel and For a level down and Clear all; and Sort, one choice and Reverse order. `list` nil leaves the
/// count alone.
struct ListMenus: View {
    @Environment(AppModel.self) private var app
    let caption: String
    let list: LibraryList?
    var choices: [ListChoice] = []

    var body: some View {
        Text(caption).font(.system(size: 30)).foregroundStyle(Theme.secondary).padding(.trailing, 8)
        if let list {
            let filters = app.filtersBinding(list)
            let offered = app.filtersOffered(list)
            Menu {
                ForEach(offered, id: \.self) { Toggle($0.title, isOn: filters.isOn($0)) }
                if let pick = list.pick, !choices.isEmpty {
                    Picker(pick.title, selection: filters.pick) {
                        Text(pick.any).tag(UID?.none)
                        ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .pickerStyle(.menu)
                }
                if app.offersAudience(list) {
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
                let name = choices.first { $0.id == filters.wrappedValue.pick }?.name
                MenuLabel(key: "Filter", value: filters.wrappedValue.summary(offered, pickName: name))
            }
            if !list.sorts.isEmpty {
                let sort = app.sortBinding(list)
                Menu {
                    Picker("Sort", selection: sort) {
                        ForEach(list.sorts, id: \.self) { Text($0.title) }
                    }
                    Toggle("Reverse order", isOn: app.reversedBinding(list))
                } label: {
                    MenuLabel(key: "Sort", value: sort.wrappedValue.title)
                }
            }
        }
    }
}

struct GridView: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CollectionsModel.self) private var collections
    @Environment(Browser.self) private var browser
    let kind: ItemKind
    @State private var stations: [Station]?
    @State private var held: [Item.ID: WatchState]?

    static let columns = Array(repeating: GridItem(.fixed(260), spacing: 40, alignment: .top), count: 6)

    private var list: LibraryList { kind == .movie ? .movies : .shows }

    private var view: GridTab { browser.gridTabs[kind] ?? .titles }

    var body: some View {
        let catalog = model.catalog
        let filters = app.filters(list)
        let follows = app.followsWatch(list)
        let items = catalog.holding(follows ? held : nil).grid(
            kind, filters: filters.on, sort: app.sort(list), reversed: app.reversed(list), genre: filters.pick,
            audience: filters.audience,
            favorites: app.favorites.ids)
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                ViewTabs(
                    options: GridTab.tabs(kind, playlists: playlists.offersView(PlaylistKind(holding: kind))),
                    label: { $0.title(kind) },
                    selection: Binding(get: { view }, set: { browser.gridTabs[kind] = $0 }),
                    trailing: {
                        ListMenus(
                            caption: caption(items.count, filters), list: view == .titles ? list : nil,
                            choices: catalog.genres(kind).map(ListChoice.init))
                    })
                switch view {
                case .playlists: PlaylistTiles(kind: PlaylistKind(holding: kind))
                case .collections: CollectionTiles()
                case .stations: StationTiles(kind: PlaylistKind(holding: kind), list: $stations)
                case .titles: grid(items)
                }
            }
            .padding(EdgeInsets(top: shellTop + 8, leading: 80, bottom: 60, trailing: 80))
        }
        .scrollClipDisabled()
        .holdingWatch(
            $held, of: model, paced: follows,
            key: "\(app.sort(list).rawValue)/\(app.reversed(list))/\(filters.hashValue)"
        )
    }

    private func caption(_ shown: Int, _ filters: ListFilters) -> String {
        switch view {
        case .titles:
            return list.count(
                shown, of: model.catalog.total(kind, kids: filters.audience == .kids), filtered: !filters.isEmpty)
        case .playlists:
            let count = playlists.playlists(PlaylistKind(holding: kind)).count
            return Format.count(count, "playlist")
        case .collections:
            let count = collections.collections.count
            return Format.count(count, "collection")
        case .stations: return StationTiles.count(stations)
        }
    }

    @ViewBuilder
    private func grid(_ items: [Item]) -> some View {
        if items.isEmpty {
            Text(kind == .movie ? "No movies match." : "No shows match.").font(.system(size: 30))
                .foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(80)
        }
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 50) {
            ForEach(items) { Tile(item: $0) }
        }
        .focusSection()
    }
}

struct MenuLabel: View {
    let key: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Text(key).opacity(0.6)
            Text(value)
            Image(systemName: "chevron.down").font(.system(size: 20, weight: .bold))
        }
    }
}

/// A control on a library screen's tab line or a detail screen's button row.
struct ChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 30, weight: .semibold))
            .padding(.horizontal, 26)
            .frame(height: 56)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.control))
            .modifier(FocusLift(radius: 12))
    }
}

struct PersonView: View {
    @Environment(CatalogModel.self) private var model
    @Environment(AppModel.self) private var app
    let id: Person.ID
    @State private var found: (Person, [Item])?
    @State private var loaded = false
    @State private var image: UIImage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                if let person = found?.0, let items = found?.1 {
                    HStack(spacing: 40) {
                        Headshot(name: person.name, color: Theme.placeholder(person.id), image: image, size: 160)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(person.name).font(.system(size: 64, weight: .bold))
                            Text(items.count == 1 ? "1 title" : "\(items.count) titles").font(.system(size: 30))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                    LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
                        ForEach(items) { Tile(item: model.catalog.item($0.id) ?? $0) }
                    }
                } else if loaded {
                    Text("Not available").font(.system(size: 34)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(80)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(80)
                }
            }
            .padding(Theme.safeArea)
        }
        .scrollClipDisabled()
        .background(Theme.ground)
        .ignoresSafeArea()
        .task(id: id) {
            found = await model.person(id)
            loaded = true
            if let url = found?.0.headshotUrl {
                image = await app.artwork?.image(url: url, maxPixel: 320).map(UIImage.init(cgImage:))
            }
        }
    }
}
