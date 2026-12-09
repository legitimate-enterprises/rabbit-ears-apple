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
                    Button {
                        browser.open(.collection(collection.id))
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            ArtSquare(
                                id: collection.id, aspect: 2 / 3, collection: true, placeholder: .collection,
                                badges: StatusBadges(id: collection.id, scope: .collection)
                            )
                            .overlay(alignment: .topTrailing) {
                                WatchDot(
                                    status: catalog.catalog.watchStatus(ofMovies: model.movieIds[collection.id] ?? []))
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
                }
            }
            if let error = model.error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error) }
        }
        .task { await model.load() }
    }
}

/// One collection: its art, name and overview, then its movies in release order.
struct CollectionView: View {
    @Environment(Services.self) private var services
    @Environment(CatalogModel.self) private var catalog
    @Environment(AppModel.self) private var app
    let id: UID
    @State private var movies: [Item]?
    @State private var addTarget: PlaylistTarget?

    var body: some View {
        let collection = services.collections.collections.first { $0.id == id }
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let collection { header(collection) }
                ShuffleButton(items: movies ?? [])
                if let movies {
                    if movies.isEmpty { EmptyNote(text: "No movies in this collection yet.") }
                    ColumnGrid(.posters) {
                        ForEach(movies) { movie in Tile(item: catalog.catalog.item(movie.id) ?? movie) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
                if let error = services.collections.error {
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.error)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 16, bottom: 20, trailing: 16))
        }
        .pulling {
            async let list: Void = services.collections.load()
            // The movies the server could not answer stay as shown.
            movies = await services.collections.movies(of: id) ?? movies
            await list
        }
        .background(Theme.ground)
        .navigationTitle(collection?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if app.activeProfile?.kind == .adult, let collection { more(collection) }
        }
        .addToPlaylist($addTarget)
        .task(id: id) { movies = await services.collections.movies(of: id) }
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

    private func more(_ collection: MovieCollection) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                AddToButtons(target: $addTarget, itemIds: [], kind: .movies, collectionId: collection.id)
                DownloadMenu(.collection(collection))
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
        }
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

/// Shuffle on a collection; absent when none of its movies has a file.
private struct ShuffleButton: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let items: [Item]

    var body: some View {
        if items.contains(where: VideoQueue.shuffles) {
            Button {
                browser.shuffle(items, downloads: app.downloads, profile: catalog.profileId)
            } label: {
                Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle(fullWidth: true))
        }
    }
}
