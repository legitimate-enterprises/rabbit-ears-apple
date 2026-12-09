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
    }
}

/// One collection: its movies in release order. An adult adds it to a movies playlist or station.
struct CollectionScreen: View {
    @Environment(CollectionsModel.self) private var collections
    @Environment(CatalogModel.self) private var catalog
    let id: UID
    @State private var movies: [Item]?

    var body: some View {
        let collection = collections.collections.first(where: { $0.id == id })
        Group {
            if let collection {
                grid(collection)
            } else {
                ContentUnavailableView("Not available", systemImage: "questionmark.square.dashed")
            }
        }
        .task(id: collection) { movies = await collections.movies(of: id) }
    }

    private func grid(_ collection: MovieCollection) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(collection)
                if let movies {
                    if movies.isEmpty {
                        Text("No movies in this collection yet.").foregroundStyle(Theme.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 14, alignment: .top)], spacing: 16) {
                        ForEach(movies) { movie in Tile(item: catalog.catalog.item(movie.id) ?? movie) }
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
        HStack(alignment: .top, spacing: 24) {
            Art(
                id: collection.id, aspect: 2 / 3, radius: 10, collection: true, placeholder: .collection,
                badges: StatusBadges(id: collection.id, scope: .collection)
            )
            .frame(width: 150)
            VStack(alignment: .leading, spacing: 12) {
                Text(collection.name).font(.system(size: 26, weight: .bold))
                Text(collection.summary).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                Flow {
                    ShuffleButton(items: movies ?? [])
                    PlaylistMenu(collectionId: collection.id, kind: .movies, asButton: true)
                    StationMenu(collectionId: collection.id, kind: .movies, asButton: true)
                    DownloadButton(target: .collection(collection))
                }
                if let overview = collection.overview {
                    Text(overview).font(.system(size: 13)).foregroundStyle(Theme.synopsis)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            }
        }
    }
}
