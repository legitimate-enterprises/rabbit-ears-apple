import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct GridView: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(Services.self) private var services
    let kind: ItemKind
    @State private var view = GridTab.titles
    @State private var listCount = ""
    @State private var selection = Selection()
    @State private var reloader = Reloader()

    static let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)

    private var list: LibraryList { kind == .movie ? .movies : .shows }

    var body: some View {
        let filters = app.filters(list)
        let items = titles(filters)
        let total = model.catalog.total(kind, kids: filters.on.contains(.kids))
        let title = (kind == .movie ? LibraryTab.movies : .tv).rawValue
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TitleLine(
                    title: title,
                    count: view == .titles
                        ? list.count(items.count, of: total, filtered: !filters.isEmpty, noun: false) : listCount)
                ControlledTabs(
                    options: GridTab.tabs(kind, playlists: services.playlists.offersView(PlaylistKind(holding: kind))),
                    title: { $0.title(kind) },
                    selection: $view,
                    spec: view == .titles
                        ? ListSpec(
                            list: list, choices: model.catalog.genres(kind).map(ListChoice.init), shown: items.count)
                        : nil)
                switch view {
                case .playlists: PlaylistsList(kind: PlaylistKind(holding: kind), count: $listCount)
                case .collections: CollectionsGrid(count: $listCount)
                case .stations: StationsList(kind: PlaylistKind(holding: kind), count: $listCount)
                case .titles:
                    if items.isEmpty {
                        Text(emptyText).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(40)
                    }
                    LazyVGrid(columns: Self.columns, spacing: 14) {
                        ForEach(items) { Tile(item: $0).selectable($0.id) }
                    }
                }
            }
            .padding(EdgeInsets(top: 0, leading: 20, bottom: 20, trailing: 20))
        }
        .environment(reloader)
        .pulling { await reload() }
        .collapsedTitle(title)
        .toolbar { BrowseToolbar() }
        .selecting(selection, view == .titles ? (kind == .movie ? .movie : .show) : nil)
        .onAppear {
            // Every title matching the filters, not only those scrolled in.
            selection.source = .init { titles(app.filters(list)).map(\.id) }
        }
    }

    private func titles(_ filters: ListFilters) -> [Item] {
        model.catalog.grid(
            kind, filters: filters.on, sort: app.sort(list), reversed: app.reversed(list), genre: filters.pick,
            favorites: app.favorites.ids, onDevice: app.downloadedFilter)
    }

    private func reload() async {
        switch view {
        case .titles: await model.load()
        case .collections: await services.collections.load()
        case .playlists: await services.playlists.load()
        case .stations: await reloader.action?()
        }
    }

    private var emptyText: String {
        if app.downloads?.downloadedOnly == true { return "Nothing downloaded here yet." }
        return kind == .movie ? "No movies match." : "No shows match."
    }
}
