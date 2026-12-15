import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A library screen's views; the first label lines up with the content below.
struct ViewTabs<Option: Hashable>: View {
    let options: [Option]
    let label: (Option) -> String
    @Binding var selection: Option

    var body: some View {
        if options.count > 1 {
            HStack(spacing: 2) {
                ForEach(options, id: \.self) { option in
                    ViewTab(title: label(option), current: selection == option) { selection = option }
                }
            }
            .padding(.leading, -10)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("View")
        }
    }
}

private struct ViewTab: View {
    let title: String
    let current: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium)).fixedSize()
                .foregroundStyle(current || hovered ? .white : Theme.secondary)
                .padding(.vertical, 6).padding(.horizontal, 10)
                .background(current ? Theme.border : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

struct GridView: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    let kind: ItemKind
    @State private var view = GridTab.titles
    @State private var selection = Selection()
    @State private var held: [Item.ID: WatchState]?

    private var list: LibraryList { kind == .movie ? .movies : .shows }

    var body: some View {
        let filters = app.filters(list)
        let follows = app.followsWatch(list)
        let items = model.catalog.holding(follows ? held : nil).grid(
            kind, filters: filters.on, sort: app.sort(list), reversed: app.reversed(list), genre: filters.pick,
            audience: filters.audience,
            favorites: app.favorites.ids, onDevice: app.downloadedFilter)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    ViewTabs(
                        options: GridTab.tabs(
                            kind, playlists: playlists?.offersView(PlaylistKind(holding: kind)) == true),
                        label: { $0.title(kind) },
                        selection: $view)
                    Spacer()
                    SelectButton(selection: selection, kind: view == .titles ? selectKind : nil)
                }
                switch view {
                case .titles:
                    ListBar(list: list, choices: model.catalog.genres(kind).map(ListChoice.init))
                    grid(items)
                case .playlists: PlaylistGrid(kind: PlaylistKind(holding: kind))
                case .collections: CollectionGrid()
                case .stations: StationGrid(kind: PlaylistKind(holding: kind))
                }
            }
            .padding(EdgeInsets(top: 10, leading: 22, bottom: 24, trailing: 22))
        }
        .selectionBar(selection, selectKind, order: items.map(\.id))
        .onChange(of: view) { selection.end() }
        .holdingWatch(
            $held, of: model, paced: follows,
            key: "\(app.sort(list).rawValue)/\(app.reversed(list))/\(filters.hashValue)"
        )
        .navigationSubtitle(
            list.count(
                items.count, of: model.catalog.total(kind, kids: filters.audience == .kids), filtered: !filters.isEmpty
            ))
    }

    private var selectKind: SelectKind { kind == .movie ? .movie : .show }

    @ViewBuilder
    private func grid(_ items: [Item]) -> some View {
        if items.isEmpty {
            Text(emptyText).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(40)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 14, alignment: .top)], spacing: 16) {
            let order = items.map(\.id)
            ForEach(items) { Tile(item: $0).selectable(selection, $0.id, in: order) }
        }
    }

    private var emptyText: String {
        if app.downloads?.downloadedOnly == true { return "Nothing downloaded here yet." }
        return kind == .movie ? "No movies match." : "No shows match."
    }
}
