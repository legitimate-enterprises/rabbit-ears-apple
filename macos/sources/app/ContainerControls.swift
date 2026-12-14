import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A playlist's or collection's play order as the profile sees it, and the profile's place there.
struct ContainerOrder: Equatable {
    let itemIds: [UID]
    /// Each row's entry; a collection's rows are its movies.
    let entryIds: [UID]
    let titles: [String]
    var place: ContainerPlace?
    /// What Add to playlist and Add to station add from a playlist: its entries' items, as iOS adds.
    var entryItemIds: [UID] = []

    var play: ContainerPlay { ContainerPlay(place: place, titles: titles) }

    /// The item Play plays, which Watch together plays too.
    var playItemId: UID? { itemIds.indices.contains(play.index) ? itemIds[play.index] : nil }

    /// The entry the current-row marker is on; nil without a place, or once it is complete.
    var currentEntry: UID? {
        guard let row = place?.current, entryIds.indices.contains(row) else { return nil }
        return entryIds[row]
    }

    /// The row an entry's rows begin at, which a click on its row plays from.
    func start(of entryId: UID) -> Int? { entryIds.firstIndex(of: entryId) }

    /// Skip to next from the current row: that row's item and the next row's.
    var skip: Skip? {
        guard let row = place?.current, itemIds.indices.contains(row) else { return nil }
        return Skip(index: row, itemId: itemIds[row], next: itemIds.indices.contains(row + 1) ? itemIds[row + 1] : nil)
    }

    struct Skip {
        let index: Int
        let itemId: UID
        /// Nil past the last row, which completes the run.
        let next: UID?
    }
}

extension CatalogModel {
    /// More's progress rows over a playlist's or collection's place; Start over goes on to `playFirst`.
    func progressRows(
        _ container: ProgressContainer, order: ContainerOrder?, playFirst: @escaping () -> Void
    ) -> [MenuEntry: () -> Void] {
        var rows: [MenuEntry: () -> Void] = [.clearProgress: { Task { await self.clearProgress(container) } }]
        if let first = order?.itemIds.first {
            rows[.startOverProgress] = {
                Task {
                    await self.startOver(container, first: first)
                    playFirst()
                }
            }
        }
        if let skip = order?.skip {
            rows[.skipToNext] = {
                Task { await self.skip(container, from: skip.index, itemId: skip.itemId, next: skip.next) }
            }
        }
        return rows
    }
}

extension ContainerOrder {
    init(rows: [PlayOrderRow]) {
        itemIds = rows.map(\.itemId)
        entryIds = rows.map(\.entryId)
        titles = rows.map { $0.item.map(Catalog.title) ?? $0.video?.title ?? $0.song?.title ?? "" }
    }

    init(movies: [Item]) {
        itemIds = movies.map(\.id)
        entryIds = itemIds
        titles = movies.map(Catalog.title)
    }
}

extension PlaylistOwnerActions {
    /// The owner's section of a playlist's More; nil for one shared with the profile.
    init?(_ playlist: Playlist) {
        guard playlist.isOwned else { return nil }
        self.init(share: true, editRules: playlist.smart == true, rename: true, delete: true)
    }
}

/// Play or Resume, the one-line span of what it plays, then Shuffle as a gray icon.
struct ContainerPlayButtons: View {
    let label: String
    var span: String?
    var playId: UID?
    let play: () -> Void
    var shuffle: (() -> Void)?
    /// In a Watch together, Play plays for every member.
    var together: WatchTogetherModel?

    var body: some View {
        let shared = together?.inSync == true ? together : nil
        Button {
            if let shared { Task { await shared.playTogether() } } else { play() }
        } label: {
            Label(shared != nil ? "Play Together" : label, systemImage: "play.fill")
        }
        .buttonStyle(PrimaryButtonStyle()).fixedSize().needsServer(.play, playId)
        if let span {
            Text(span).font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: 260, alignment: .leading)
        }
        if let shuffle {
            Button(action: shuffle) { Image(systemName: "shuffle").foregroundStyle(Theme.secondary) }
                .buttonStyle(SecondaryButtonStyle()).fixedSize()
                .help("Shuffle").accessibilityLabel("Shuffle")
        }
    }
}

/// A row of a playlist's or collection's listing: its number, or on the current row an amber play
/// glyph over a faint amber band.
struct NumberedRow<Content: View>: View {
    let number: Int
    let current: Bool
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if current {
                    Image(systemName: "play.fill").font(.system(size: 10)).accessibilityLabel("Current")
                } else {
                    Text("\(number)").monospacedDigit()
                }
            }
            .font(.system(size: 13)).foregroundStyle(current ? Theme.amber : Theme.secondary)
            .frame(width: 22, alignment: .trailing)
            content
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(current ? Theme.amber.opacity(0.08) : .clear, in: .rect(cornerRadius: 8))
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// Plays a playlist: music in the music player, any other kind through the video player's queue, which moves
/// the profile's place there.
@MainActor
struct PlaylistPlayer {
    let playlists: PlaylistsModel
    let browser: Browser
    let music: MusicPlayer?
    let app: AppModel

    /// From row `index` of the play order, or a Shuffle of it.
    func play(_ playlist: Playlist, at index: Int = 0, shuffled: Bool = false) {
        Task {
            guard let rows = await playlists.playOrder(of: playlist.id) else { return }
            if playlist.kind == .music {
                // The music player's queue holds only the songs, so the row counts among those.
                let start = rows.prefix(index).filter { $0.song != nil }.count
                await music?.play(
                    rows.songs, from: start, source: playlist.name, playlistId: playlist.id, shuffled: shuffled)
            } else if shuffled {
                let items = rows.compactMap { $0.item ?? $0.video.map(Item.init(video:)) }
                browser.shuffle(items, downloads: app.downloads, profile: playlists.profileId)
            } else if let queue = await playlists.queue(
                playlist, at: index, item: rows.indices.contains(index) ? rows[index].itemId : nil)
            {
                browser.play(queue)
            }
        }
    }

    /// Row `index` alone, as a Watch together plays it, outside the playlist's place.
    func play(
        _ playlist: Playlist, at index: Int, from position: Int64, together: WatchTogetherModel,
        in catalog: CatalogModel
    ) {
        Task {
            guard let rows = await playlists.playOrder(of: playlist.id), rows.indices.contains(index),
                let item = rows[index].item ?? rows[index].video.map(Item.init(video:))
            else { return }
            browser.play(item, in: catalog.catalog, from: position, together: together)
        }
    }

    /// Marks every row watched or not; a playlist's place stays where it is.
    func setWatched(_ watched: Bool, _ playlist: Playlist, catalog: CatalogModel) {
        Task {
            guard let rows = await playlists.playOrder(of: playlist.id) else { return }
            await catalog.setWatched(watched, for: rows.compactMap { $0.item ?? $0.video.map(Item.init(video:)) })
            await playlists.load()
            browser.revision += 1
        }
    }
}

extension PlaylistsModel {
    /// The playlist's play order and, where it keeps one, the profile's place; `kept` reads the replica's
    /// place alone, as a tile must.
    func order(of playlist: Playlist, catalog: CatalogModel, kept: Bool = false) async -> ContainerOrder? {
        guard let rows = await playOrder(of: playlist.id) else { return nil }
        var order = ContainerOrder(rows: rows)
        order.entryItemIds = await entries(of: playlist.id)?.compactMap(\.itemId) ?? []
        if MenuSubject.playlist(playlist.kind).keepsProgress {
            let container = ProgressContainer.playlist(playlist.id)
            order.place =
                kept
                ? await catalog.keptPlace(in: container, items: order.itemIds)
                : await catalog.place(in: container, items: order.itemIds)
        }
        return order
    }
}

extension Playlist {
    /// Its artwork's shape: an album's, a video's or a poster's.
    var aspect: CGFloat {
        switch kind {
        case .music: 1
        case .youtube: 16 / 9
        default: 2 / 3
        }
    }

    /// Video playlists carry watch marks: watched once every row the profile sees is.
    var watchStatus: WatchStatus? {
        kind == .music ? nil : WatchStatus(unwatched: unwatchedCount ?? 0, of: itemCount)
    }
}

/// A playlist's More, its owner's section last; with `tile`, a tile's right-click menu.
struct PlaylistMore: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(MusicPlayer.self) private var music: MusicPlayer?
    @Environment(Browser.self) private var browser
    let playlist: Playlist
    var order: ContainerOrder?
    var tile = false
    var together: WatchTogetherModel?

    var body: some View {
        let status = playlist.watchStatus
        let menu = MoreMenu(
            subject: .playlist(playlist.kind), adult: app.isAdult, hasProgress: order?.place?.resumes == true,
            downloads: app.downloads != nil, owner: PlaylistOwnerActions(playlist),
            tile: tile
                ? MenuTile(
                    resume: order?.play.resume == true, watched: status.map { $0 == .watched },
                    favorite: app.favorites.contains(playlist.id)) : nil,
            watchTogether: together?.canOpen == true)
        MenuSections(menu: menu, actions: actions(status))
    }

    private func actions(_ status: WatchStatus?) -> MenuActions {
        let player = PlaylistPlayer(playlists: playlists, browser: browser, music: music, app: app)
        var actions = MenuActions(
            play: { player.play(playlist, at: order?.play.index ?? 0) }, favoriteId: playlist.id,
            download: .playlist(playlist),
            add: order.flatMap {
                $0.entryItemIds.isEmpty ? nil : AddTarget(itemIds: $0.entryItemIds, kind: playlist.kind)
            },
            run: catalog.progressRows(.playlist(playlist.id), order: order) { player.play(playlist, at: 0) },
            setImage: { browser.imaging = ImageRequest(playlist: playlist, profileId: playlists.profileId) })
        if let together { actions.run[.watchTogether] = { Task { await together.open() } } }
        actions.run[.share] = { browser.sharing = playlist }
        actions.run[.editRules] = { browser.smartRules = SmartRulesRequest(target: .playlist(playlist)) }
        actions.run[.rename] = { browser.naming = PlaylistNameRequest(renaming: playlist) }
        actions.run[.delete] = { browser.deleting = playlist }
        if let status { actions.markWatched = { player.setWatched(status.toggled, playlist, catalog: catalog) } }
        if playlist.imageUrl != nil {
            actions.removeImage = {
                let target = ImageTarget.playlist(profileId: playlists.profileId, playlistId: playlist.id)
                Task {
                    if await CustomImageModel(client: playlists.client).remove(from: target) { await playlists.load() }
                }
            }
        }
        return actions
    }
}

extension CollectionsModel {
    /// The collection's movies in order and the profile's place among them; `kept` reads the replica's place
    /// alone, as a tile must.
    func order(of id: UID, movies: [Item], catalog: CatalogModel, kept: Bool = false) async -> ContainerOrder {
        var order = ContainerOrder(movies: movies)
        order.place =
            kept
            ? await catalog.keptPlace(in: .collection(id), items: order.itemIds)
            : await catalog.place(in: .collection(id), items: order.itemIds)
        return order
    }
}

/// A collection's More; with `tile`, its tile's right-click menu.
struct CollectionMore: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(CollectionsModel.self) private var collections
    @Environment(Browser.self) private var browser
    let collection: MovieCollection
    let movies: [Item]
    var order: ContainerOrder?
    var tile = false
    var together: WatchTogetherModel?

    var body: some View {
        let status = catalog.catalog.watchStatus(ofMovies: movies.map(\.id))
        let menu = MoreMenu(
            subject: .collection, adult: app.isAdult, hasProgress: order?.place?.resumes == true,
            downloads: app.downloads != nil,
            tile: tile
                ? MenuTile(
                    resume: order?.play.resume == true, watched: status == .watched,
                    favorite: app.favorites.contains(collection.id)) : nil,
            watchTogether: together?.canOpen == true)
        MenuSections(menu: menu, actions: actions(status))
    }

    private func actions(_ status: WatchStatus) -> MenuActions {
        var actions = MenuActions(
            play: { play(at: order?.play.index ?? 0) },
            markWatched: { Task { await catalog.setWatched(status.toggled, for: movies) } },
            favoriteId: collection.id, download: .collection(collection),
            add: AddTarget(collectionId: collection.id, kind: .movies),
            run: catalog.progressRows(.collection(collection.id), order: order) { play(at: 0) })
        if let together { actions.run[.watchTogether] = { Task { await together.open() } } }
        return actions
    }

    private func play(at index: Int) {
        CollectionPlayer(collections: collections, browser: browser).play(collection, at: index, movies: movies)
    }
}

/// Plays a collection's movies in order through the video player's queue, which moves the profile's place there.
@MainActor
struct CollectionPlayer {
    let collections: CollectionsModel
    let browser: Browser

    func play(_ collection: MovieCollection, at index: Int, movies: [Item]) {
        Task {
            let item = movies.indices.contains(index) ? movies[index].id : nil
            if let queue = await collections.queue(collection, at: index, item: item) { browser.play(queue) }
        }
    }
}
