import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct GridView: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(Services.self) private var services
    let kind: ItemKind
    @State private var view = GridTab.titles
    @State private var selection = Selection()
    @State private var reloader = Reloader()
    @State private var held: [Item.ID: WatchState]?

    private var list: LibraryList { kind == .movie ? .movies : .shows }

    var body: some View {
        let filters = app.filters(list)
        let items = titles(filters)
        let title = (kind == .movie ? LibraryTab.movies : .tv).title
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ControlledTabs(
                    options: GridTab.tabs(kind, playlists: services.playlists.offersView(PlaylistKind(holding: kind))),
                    title: { $0.title(kind) },
                    selection: $view,
                    spec: view == .titles
                        ? ListSpec(
                            list: list, choices: model.catalog.genres(kind).map(ListChoice.init), shown: items.count)
                        : nil)
                switch view {
                case .playlists: PlaylistsList(kind: PlaylistKind(holding: kind))
                case .collections: CollectionsGrid()
                case .stations: StationsList(kind: PlaylistKind(holding: kind))
                case .titles:
                    if items.isEmpty {
                        Text(emptyText).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(40)
                    }
                    ColumnGrid(.posters) {
                        ForEach(items) { Tile(item: $0).selectable($0.id) }
                    }
                }
            }
            .padding(EdgeInsets(top: 0, leading: 20, bottom: 20, trailing: 20))
        }
        .environment(reloader)
        .pulling { await reload() }
        .barTitle(title)
        .selecting(selection, view == .titles ? (kind == .movie ? .movie : .show) : nil)
        .onAppear {
            // Every title matching the filters, not only those scrolled in.
            selection.source = .init { titles(app.filters(list)).map(\.id) }
        }
        .holdingWatch(
            $held, of: model, paced: app.followsWatch(list),
            key: "\(app.sort(list).rawValue)/\(app.reversed(list))/\(filters.hashValue)"
        )
    }

    private func titles(_ filters: ListFilters) -> [Item] {
        model.catalog.holding(app.followsWatch(list) ? held : nil).grid(
            kind, filters: filters.on, sort: app.sort(list), reversed: app.reversed(list), genre: filters.pick,
            audience: filters.audience,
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

/// A grid with as many columns as the layout gives its kind: three posters across on a phone, six
/// on a wide iPad.
struct ColumnGrid<Content: View>: View {
    @Environment(\.shellLayout) private var layout
    let kind: GridKind
    /// Columns that are not the layout's, for a grid in a narrower pane.
    var count: Int?
    var spacing: CGFloat = 14
    @ViewBuilder var content: Content

    init(_ kind: GridKind, count: Int? = nil, spacing: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.count = count
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        let gap: CGFloat = layout.wide ? 18 : kind == .videos ? 12 : 10
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: count ?? layout.columns(kind)),
            spacing: layout.wide ? 20 : spacing
        ) { content }
    }
}
