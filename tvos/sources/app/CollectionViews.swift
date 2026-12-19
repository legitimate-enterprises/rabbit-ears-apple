import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The movie collections the profile may see, to open; Apple TV never edits them.
struct CollectionTiles: View {
    @Environment(CollectionsModel.self) private var collections

    var body: some View {
        if collections.collections.isEmpty {
            Text("No collections yet.").font(.system(size: 30)).foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity).padding(80)
        }
        LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
            ForEach(collections.collections) { CollectionTile(collection: $0) }
        }
        .focusSection()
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
            VStack(alignment: .leading, spacing: 14) {
                ArtBlock(id: collection.id, aspect: 2 / 3, collection: true, placeholder: .collection)
                    .overlay(alignment: .topTrailing) {
                        WatchDot(
                            status: catalog.catalog.watchStatus(ofMovies: collections.movieIds[collection.id] ?? []))
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(collection.name).font(.system(size: 28, weight: .semibold)).lineLimit(2)
                    Text(collection.summary).font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .buttonStyle(CardButtonStyle())
    }
}

/// A collection: its art, name and overview, then its movies in release order; a movie's Play plays on through it.
struct CollectionView: View {
    @Environment(CollectionsModel.self) private var collections
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    let id: UID
    @State private var movies: [Item]?
    @State private var place: ContainerPlace?
    @State private var together: WatchTogetherModel?
    @FocusState private var movie: Item.ID?

    var body: some View {
        let collection = collections.collections.first { $0.id == id }
        let shown = (movies ?? []).map { model.catalog.item($0.id) ?? $0 }
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                if let collection {
                    HStack(alignment: .top, spacing: 56) {
                        ArtBlock(id: id, aspect: 2 / 3, radius: 16, collection: true, placeholder: .collection)
                            .frame(width: 300)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(collection.name).font(.system(size: 80, weight: .bold)).lineLimit(2)
                                .minimumScaleFactor(0.6)
                            Text(collection.summary).font(.system(size: 30)).foregroundStyle(Theme.secondary)
                                .padding(.top, 12)
                            if let overview = collection.overview {
                                Text(overview).font(.system(size: 28)).foregroundStyle(Theme.synopsis).lineLimit(4)
                                    .padding(.top, 30)
                            }
                            TogetherActions(together: together) {
                                controls(collection, shown).padding(.top, 32).focusSection()
                            }
                        }
                    }
                    .headerFocusSection()
                    if movies != nil {
                        LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                                Tile(item: item, current: index == place?.current) {
                                    play(collection, at: index, item: item.id)
                                }
                                .focused($movie, equals: item.id)
                            }
                        }
                        .focusSection()
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(80)
                    }
                } else {
                    Text("Not available").font(.system(size: 34)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(80)
                }
            }
            .padding(Theme.safeArea)
        }
        .scrollClipDisabled()
        .revealsHeaderOnFocus()
        // Opens on the first movie, not on the controls above it.
        .defaultFocus($movie, movies?.first?.id)
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .task(id: id) {
            movies = await collections.movies(of: id)
            await loadPlace()
        }
        // A play here that moved the place, or a watch change naming the collection or one of its movies.
        .task(id: browser.returns) { if movies != nil { await loadPlace() } }
        .refreshingOnWatch(of: Set((movies ?? []).map(\.id)).union([id])) { if movies != nil { await loadPlace() } }
        .modifier(ContainerTogether(item: playing(shown), together: $together))
    }

    private func loadPlace() async {
        place = await model.place(in: .collection(id), items: (movies ?? []).map(\.id))
    }

    /// What Play plays: the place's movie, else the first.
    private func playing(_ movies: [Item]) -> Item? {
        let index = ContainerPlay(place: place, titles: movies.map(Catalog.title)).index
        return movies.indices.contains(index) ? movies[index] : nil
    }

    private func controls(_ collection: MovieCollection, _ movies: [Item]) -> some View {
        let button = ContainerPlay(place: place, titles: movies.map(Catalog.title))
        let status = model.catalog.watchStatus(ofMovies: movies.map(\.id))
        return HStack(spacing: 20) {
            if !movies.isEmpty {
                Button {
                    play(collection, at: button.index, item: place?.itemId)
                } label: {
                    Label(button.label, systemImage: "play.fill")
                }
                .buttonStyle(TVButtonStyle(primary: true))
                PlaySpan(text: button.span)
            }
            ShuffleButton(items: movies, browser: browser, app: app, profile: model.profileId)
            WatchedButton(status: status) { Task { await model.setWatched(status.toggled, for: movies) } }
            FavoriteButton(id: collection.id)
            MoreButton(
                menu: MoreMenu(
                    subject: .collection, adult: app.activeProfile?.kind == .adult,
                    hasProgress: place?.resumes == true, downloads: false, watchTogether: together?.canOpen == true
                ).sections,
                adding: AddTarget(collectionId: collection.id, kind: .movies)
            ) { entry in
                perform(entry, collection, movies)
            }
        }
    }

    private func perform(_ entry: MenuEntry, _ collection: MovieCollection, _ movies: [Item]) {
        let container = ProgressContainer.collection(collection.id)
        switch entry {
        case .startOverProgress:
            guard let first = movies.first else { return }
            Task {
                await model.startOver(container, first: first.id)
                if let queue = await collections.queue(collection, at: 0) { browser.play(queue, from: 0) }
                await loadPlace()
            }
        case .skipToNext:
            guard let index = place?.current, movies.indices.contains(index) else { return }
            let next = movies.indices.contains(index + 1) ? movies[index + 1].id : nil
            Task {
                await model.skip(container, from: index, itemId: movies[index].id, next: next)
                await loadPlace()
            }
        case .clearProgress:
            Task {
                await model.clearProgress(container)
                await loadPlace()
            }
        case .watchTogether: Task { await together?.open() }
        default: break
        }
    }

    private func play(_ collection: MovieCollection, at index: Int, item: UID?) {
        Task { if let queue = await collections.queue(collection, at: index, item: item) { browser.play(queue) } }
    }
}

/// `Collections  A  B` under a movie's details; each opens its collection.
struct CollectionsLine: View {
    @Environment(Browser.self) private var browser
    let collections: [MovieCollection]

    var body: some View {
        HStack(spacing: 16) {
            Text("Collections").font(.system(size: 28)).foregroundStyle(Theme.secondary).padding(.trailing, 8)
            ForEach(collections) { collection in
                Button(collection.name) { browser.open(.collection(collection.id)) }
                    .buttonStyle(ChipStyle())
            }
        }
        .focusSection()
    }
}
