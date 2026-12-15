import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Movies' Collections view: every collection the profile may see as a poster tile.
struct CollectionsGrid: View {
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var catalog

    var body: some View {
        let model = services.collections
        VStack(alignment: .leading, spacing: 14) {
            if model.collections.isEmpty { EmptyNote(text: "No collections yet.") }
            ColumnGrid(.posters) {
                ForEach(model.collections) { collection in
                    let ids = model.movieIds[collection.id] ?? []
                    Button {
                        browser.open(.collection(collection.id))
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            ArtSquare(
                                id: collection.id, aspect: 2 / 3, collection: true, placeholder: .collection,
                                badges: StatusBadges(id: collection.id, scope: .collection)
                            )
                            .overlay(alignment: .topTrailing) {
                                WatchDot(status: catalog.catalog.watchStatus(ofMovies: ids))
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(collection.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(collection.summary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .modifier(CollectionTileMenu(collection: collection, ids: ids))
                }
            }
            if let error = model.error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.red) }
        }
        .task { await model.load() }
    }
}

/// A collection tile's long-press menu, Play reading Resume while the replica keeps a place in it.
private struct CollectionTileMenu: ViewModifier {
    @Environment(CatalogModel.self) private var catalog
    let collection: MovieCollection
    let ids: [UID]
    @State private var place: ContainerPlace?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                CollectionMenu(
                    collection: collection, movies: ids.compactMap(catalog.catalog.item), place: place, tile: true)
            }
            .task(id: "\(collection.id)/\(ids.count)") { await loadPlace() }
            .refreshingOnWatch(of: Set(ids).union([collection.id])) { await loadPlace() }
    }

    private func loadPlace() async {
        place = await catalog.keptPlace(in: .collection(collection.id), items: ids)
    }
}

/// One collection: its art, name and overview, its controls, then its movies in release order.
struct CollectionView: View {
    @Environment(Services.self) private var services
    @Environment(CatalogModel.self) private var catalog
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let id: UID
    @State private var movies: [Item]?
    @State private var place: ContainerPlace?
    @State private var addTarget: PlaylistTarget?
    @State private var together: WatchTogetherModel?

    var body: some View {
        let collection = services.collections.collections.first { $0.id == id }
        let movies = (self.movies ?? []).map { catalog.catalog.item($0.id) ?? $0 }
        let play = ContainerPlay(place: place, titles: movies.map(Catalog.title))
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let collection {
                    header(collection)
                    if !movies.isEmpty { controls(collection, movies, play) }
                    if let together { TogetherNotice(model: together) }
                }
                if self.movies != nil {
                    if movies.isEmpty { EmptyNote(text: "No movies in this collection yet.") }
                    VStack(spacing: 0) {
                        ForEach(Array(movies.enumerated()), id: \.element.id) { index, movie in
                            ContainerItemRow(
                                item: movie, number: index + 1, current: place?.current == index,
                                play: collection.map { collection in { self.play(collection, at: index) } })
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
                if let error = services.collections.error {
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.red)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 16, bottom: 20, trailing: 16))
        }
        .pulling {
            async let list: Void = services.collections.load()
            // The movies the server could not answer stay as shown.
            self.movies = await services.collections.movies(of: id) ?? self.movies
            await list
        }
        .background(Theme.ground)
        .navigationTitle(collection?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { BrowseToolbar() }
        .addToPlaylist($addTarget)
        .task(id: id) { self.movies = await services.collections.movies(of: id) }
        .task(id: "\(id)/\(self.movies?.count ?? -1)") { await loadPlace() }
        .refreshingOnWatch(of: Set(self.movies?.map(\.id) ?? []).union([id])) { await loadPlace() }
        // Watch together plays the movie Play would, outside the collection's place.
        .together(on: movies.indices.contains(play.index) ? movies[play.index].id : nil, $together) { watch, ms in
            if movies.indices.contains(play.index) {
                browser.play(movies[play.index], in: catalog.catalog, from: ms, together: watch)
            }
        }
    }

    private func loadPlace() async {
        guard let ids = movies?.map(\.id) else { return }
        place = await catalog.place(in: .collection(id), items: ids)
    }

    private func controls(_ collection: MovieCollection, _ movies: [Item], _ play: ContainerPlay) -> some View {
        let shared = together.synced
        let status = catalog.catalog.watchStatus(ofMovies: movies.map(\.id))
        return ControlRow(span: play.span) {
            if together?.inLobby != true {
                PlayButton(label: together.playLabel(play.label), id: movies[play.index].id) {
                    if let shared {
                        Task { await shared.playTogether() }
                    } else {
                        self.play(collection, at: play.index)
                    }
                }
            }
        } icons: {
            if movies.contains(where: VideoQueue.shuffles) {
                ShuffleButton { browser.shuffle(movies, downloads: app.downloads, profile: catalog.profileId) }
            }
            WatchedButton(status: status) { Task { await catalog.setWatched(status.toggled, for: movies) } }
            FavoriteButton(id: collection.id).buttonStyle(.icon)
            MoreButton {
                CollectionMenu(
                    collection: collection, movies: movies, place: place, together: together, target: $addTarget)
            }
        }
    }

    private func play(_ collection: MovieCollection, at index: Int) {
        Task {
            if let queue = await services.collections.queue(collection, at: index) { browser.play(queue) }
        }
    }

    private func header(_ collection: MovieCollection) -> some View {
        VStack(spacing: 14) {
            ArtSquare(
                id: collection.id, aspect: 2 / 3, radius: 10, collection: true, placeholder: .collection,
                badges: StatusBadges(id: collection.id, scope: .collection)
            )
            .frame(width: 120)
            VStack(spacing: 6) {
                Text(collection.name).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(collection.summary).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            if let overview = collection.overview {
                Text(overview).font(.system(size: 14)).foregroundStyle(Theme.synopsis)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A collection's More, or its tile's long-press menu: its place first while it has one.
struct CollectionMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @Environment(TitleMenuState.self) private var tab: TitleMenuState?
    let collection: MovieCollection
    /// In its order.
    let movies: [Item]
    let place: ContainerPlace?
    var tile = false
    var together: WatchTogetherModel?
    var target: Binding<PlaylistTarget?>?

    var body: some View {
        let status = catalog.catalog.watchStatus(ofMovies: movies.map(\.id))
        let menu = MoreMenu(
            subject: .collection, adult: app.activeProfile?.kind == .adult, hasProgress: place?.resumes == true,
            downloads: app.downloads != nil,
            tile: tile
                ? MenuTile(
                    resume: place?.resumes == true, watched: status == .watched,
                    favorite: app.favorites.contains(collection.id))
                : nil,
            watchTogether: together.map { $0.current == nil && $0.invite == nil } ?? false)
        MenuSections(menu: menu, download: .collection(collection), act: act)
    }

    private func act(_ entry: MenuEntry) {
        switch entry {
        case .play:
            let index = place?.resumes == true ? place?.index ?? 0 : 0
            Task {
                if let queue = await services.collections.queue(collection, at: index, item: place?.itemId) {
                    browser.play(queue)
                }
            }
        case .markWatched(let watched): Task { await catalog.setWatched(!watched, for: movies) }
        case .favorite(let on): Task { await app.setFavorite(!on, collection.id) }
        case .startOverProgress, .skipToNext, .clearProgress: progress(entry)
        case .watchTogether: Task { await together?.open() }
        case .addToPlaylist, .addToStation:
            let target = PlaylistTarget(
                itemIds: [], kind: .movies, collectionId: collection.id, station: entry == .addToStation)
            if let page = self.target { page.wrappedValue = target } else { tab?.target = target }
        default: break
        }
    }

    private func progress(_ entry: MenuEntry) {
        let container = ProgressContainer.collection(collection.id)
        switch entry {
        case .startOverProgress:
            guard let first = movies.first else { return }
            Task {
                await catalog.startOver(container, first: first.id)
                if let queue = await services.collections.queue(collection, at: 0) { browser.play(queue, from: 0) }
            }
        case .skipToNext:
            guard let place, movies.indices.contains(place.index) else { return }
            let next = movies.indices.contains(place.index + 1) ? movies[place.index + 1].id : nil
            Task { await catalog.skip(container, from: place.index, itemId: movies[place.index].id, next: next) }
        case .clearProgress: Task { await catalog.clearProgress(container) }
        default: break
        }
    }
}

/// A playlist's or collection's row: its number, or on the current row an amber play glyph, its title amber
/// and the row faintly banded; art that plays it in the container, and the rest opening its page.
struct ContainerItemRow: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    let item: Item
    let number: Int
    let current: Bool
    /// Nil where nothing plays from here.
    let play: (() -> Void)?

    var body: some View {
        let catalog = model.catalog
        let plays = play != nil && !app.needsServer(.play, item.id)
        HStack(spacing: 12) {
            RowNumber(number: number, current: current)
            Button {
                play?()
            } label: {
                ArtBlock(item: item, radius: 6).frame(width: 44)
                    .overlay(alignment: .topTrailing) { WatchDot(status: catalog.watchStatus(item.id)) }
                    .overlay(alignment: .bottom) {
                        if let progress = catalog.resumeProgress(item.id) { ProgressBar(value: progress) }
                    }
                    .overlay { if plays { PlayBadge(size: 26) } }
            }
            .buttonStyle(.plain).disabled(!plays)
            .accessibilityLabel(EpisodeText.playLabel(item, catalog))
            Button {
                browser.open(item)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Catalog.title(item)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(current ? Theme.amber : Theme.primary)
                    Text(Format.subline(item, catalog)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(current ? Theme.amber.opacity(0.08) : .clear, in: .rect(cornerRadius: 8))
        .accessibilityAddTraits(current ? .isSelected : [])
        .dimmedOffline(item.id)
        .contextMenu { TitleMenu(item: item, tile: true, play: play) }
    }
}

/// A container row's number, or the current row's amber play glyph in its place.
struct RowNumber: View {
    let number: Int
    let current: Bool

    var body: some View {
        Group {
            if current {
                Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(Theme.amber)
                    .accessibilityLabel("Current")
            } else {
                Text("\(number)").font(.system(size: 15)).monospacedDigit().foregroundStyle(Theme.secondary)
            }
        }
        .frame(width: 24, alignment: .trailing)
    }
}

struct CollectionLinks: View {
    @Environment(Browser.self) private var browser
    let collections: [MovieCollection]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(collections.count == 1 ? "Collection" : "Collections").font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
            ForEach(collections) { collection in
                Button(collection.name) { browser.open(.collection(collection.id)) }
                    .buttonStyle(.plain).font(.system(size: 15)).foregroundStyle(Theme.amber)
            }
        }
    }
}
