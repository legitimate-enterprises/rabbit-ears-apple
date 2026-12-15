import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The collections a movie's details name, each opening its page.
struct InCollections: View {
    @Environment(CollectionsModel.self) private var collections: CollectionsModel?
    @Environment(Browser.self) private var browser
    let movieId: UID
    @State private var named: [MovieCollection] = []

    var body: some View {
        Flow {
            ForEach(named) { collection in
                Button(collection.name) { browser.open(.collection(collection.id)) }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
        }
        .task(id: collections?.collections) { named = await collections?.collections(of: movieId) ?? [] }
    }
}

/// Movies' Collections view: every collection the profile may see.
struct CollectionGrid: View {
    @Environment(CollectionsModel.self) private var collections

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if collections.collections.isEmpty {
                Text("No collections yet.").foregroundStyle(Theme.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 123), spacing: 14, alignment: .top)], spacing: 16) {
                ForEach(collections.collections) { CollectionTile(collection: $0) }
            }
        }
        .task { await collections.load() }
    }
}

struct CollectionTile: View {
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var catalog
    @Environment(CollectionsModel.self) private var collections
    let collection: MovieCollection
    @State private var movies: [Item] = []
    @State private var order: ContainerOrder?

    var body: some View {
        Button {
            browser.open(.collection(collection.id))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Art(
                    id: collection.id, aspect: 2 / 3, collection: true, placeholder: .collection,
                    badges: StatusBadges(id: collection.id, scope: .collection)
                )
                .overlay(alignment: .topTrailing) {
                    WatchDot(status: catalog.catalog.watchStatus(ofMovies: collections.movieIds[collection.id] ?? []))
                }
                Text(collection.name).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                Text(collection.summary).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { CollectionMore(collection: collection, movies: movies, order: order, tile: true) }
        .task(id: "\(collection.id)/\(browser.revision)") { await load() }
        .refreshingOnWatch(of: Set(movies.map(\.id)).union([collection.id])) { await load() }
    }

    private func load() async {
        movies = await collections.movies(of: collection.id) ?? []
        order = await collections.order(of: collection.id, movies: movies, catalog: catalog, kept: true)
    }
}

/// One collection: its movies in release order, played in that order from the profile's place.
struct CollectionScreen: View {
    @Environment(CollectionsModel.self) private var collections
    @Environment(CatalogModel.self) private var catalog
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let id: UID
    @State private var movies: [Item]?
    @State private var order: ContainerOrder?
    @State private var together: WatchTogetherModel?

    var body: some View {
        let collection = collections.collections.first(where: { $0.id == id })
        Group {
            if let collection {
                page(collection)
            } else {
                ContentUnavailableView("Not available", systemImage: "questionmark.square.dashed")
            }
        }
        .task(id: "\(collection?.id.description ?? "")/\(browser.revision)") { await load() }
        .refreshingOnWatch(of: Set(movies?.map(\.id) ?? []).union([id])) { await load() }
        // Watch together plays the movie Play would, outside the collection's place.
        .watchTogether(itemId: order?.playItemId, model: $together) { position, session in
            guard let index = order?.play.index, let movies, movies.indices.contains(index) else { return }
            browser.play(movies[index], in: catalog.catalog, from: position, together: session)
        }
    }

    private func load() async {
        let movies = await collections.movies(of: id)
        self.movies = movies
        order = await collections.order(of: id, movies: movies ?? [], catalog: catalog)
    }

    private func page(_ collection: MovieCollection) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(collection)
                if let movies {
                    if movies.isEmpty {
                        Text("No movies in this collection yet.").foregroundStyle(Theme.secondary)
                    }
                    VStack(spacing: 2) {
                        ForEach(Array(movies.enumerated()), id: \.element.id) { index, movie in
                            row(collection, catalog.catalog.item(movie.id) ?? movie, at: index)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(EdgeInsets(top: 18, leading: 22, bottom: 24, trailing: 22))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .pageTitle(collection.name)
    }

    private func header(_ collection: MovieCollection) -> some View {
        let movies = movies ?? []
        let status = catalog.catalog.watchStatus(ofMovies: movies.map(\.id))
        let play = order?.play
        return HStack(alignment: .top, spacing: 24) {
            Art(
                id: collection.id, aspect: 2 / 3, radius: 10, collection: true, placeholder: .collection,
                badges: StatusBadges(id: collection.id, scope: .collection)
            )
            .frame(width: 150)
            VStack(alignment: .leading, spacing: 12) {
                Text(collection.name).font(.system(size: 26, weight: .bold))
                Text(collection.summary).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                TogetherLobby(together: together)
                Flow {
                    ContainerPlayButtons(
                        label: play?.label ?? "Play", span: play?.span,
                        play: { self.play(collection, at: play?.index ?? 0) },
                        shuffle: movies.contains(where: VideoQueue.shuffles)
                            ? { browser.shuffle(movies, downloads: app.downloads, profile: catalog.profileId) } : nil,
                        together: together)
                    WatchedButton(status: status) { Task { await catalog.setWatched(status.toggled, for: movies) } }
                    FavoriteButton(id: collection.id)
                    MoreButton {
                        CollectionMore(collection: collection, movies: movies, order: order, together: together)
                    }
                    TogetherControl(together: together)
                }
                if let overview = collection.overview {
                    Text(overview).font(.system(size: 13)).foregroundStyle(Theme.synopsis)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            }
        }
    }

    /// A movie's row: a click plays the collection from it; its right-click menu is its tile's.
    private func row(_ collection: MovieCollection, _ movie: Item, at index: Int) -> some View {
        let current = order?.place?.current == index
        let catalog = catalog.catalog
        return NumberedRow(number: index + 1, current: current) {
            HStack(spacing: 12) {
                ArtBlock(item: movie, aspect: 2 / 3).frame(width: 36)
                    .overlay(alignment: .topTrailing) { WatchDot(status: catalog.watchStatus(movie.id)) }
                    .overlay(alignment: .bottom) {
                        if let progress = catalog.resumeProgress(movie.id) { ProgressBar(value: progress) }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(Catalog.title(movie)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(current ? Theme.amber : Theme.primary)
                    Text(Format.subline(movie, catalog)).font(.system(size: 12))
                        .foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer()
            }
        }
        .contentShape(.rect)
        .onTapGesture { play(collection, at: index) }
        .dimmedOffline(movie.id)
        .contextMenu {
            ItemContextMenu(
                item: movie, play: { play(collection, at: index) }, details: { browser.open(movie) })
        }
    }

    private func play(_ collection: MovieCollection, at index: Int) {
        CollectionPlayer(collections: collections, browser: browser).play(collection, at: index, movies: movies ?? [])
    }
}
