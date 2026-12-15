import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

extension PlayOrderRow {
    /// What the video player plays for the row: its movie or episode, or its video standing in as one.
    var stand: Item? { item ?? video.map(Item.init(video:)) }
}

/// A playlist's More, or its tile's long-press menu: its place first while it has one, its owner's actions last.
struct PlaylistMenu: View {
    enum Owner { case share, editRules, rename, delete }

    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @Environment(TitleMenuState.self) private var tab: TitleMenuState?
    let playlist: Playlist
    let entries: [PlaylistEntry]
    /// Its play order.
    let rows: [PlayOrderRow]
    let place: ContainerPlace?
    var tile = false
    var together: WatchTogetherModel?
    var target: Binding<PlaylistTarget?>?
    let owner: (Owner) -> Void

    var body: some View {
        let owned = playlist.isOwned
        let menu = MoreMenu(
            subject: .playlist(playlist.kind), adult: app.activeProfile?.kind == .adult,
            hasProgress: place?.resumes == true, downloads: app.downloads != nil,
            owner: owned
                ? PlaylistOwnerActions(share: true, editRules: playlist.smart == true, rename: true, delete: true)
                : nil,
            tile: tile
                ? MenuTile(
                    resume: place?.resumes == true,
                    watched: playlist.kind == .music ? nil : playlist.unwatchedCount == 0 && playlist.itemCount > 0,
                    favorite: app.favorites.contains(playlist.id))
                : nil,
            watchTogether: together.map { $0.current == nil && $0.invite == nil } ?? false)
        MenuSections(menu: menu, download: .playlist(playlist), act: act)
    }

    private func act(_ entry: MenuEntry) {
        switch entry {
        case .play, .markWatched, .favorite: tile(entry)
        case .startOverProgress, .skipToNext, .clearProgress: progress(entry)
        case .watchTogether: Task { await together?.open() }
        case .addToPlaylist, .addToStation:
            let target = PlaylistTarget(
                itemIds: entries.compactMap(\.itemId), kind: playlist.kind, station: entry == .addToStation)
            if let page = self.target { page.wrappedValue = target } else { tab?.target = target }
        case .share: owner(.share)
        case .editRules: owner(.editRules)
        case .rename: owner(.rename)
        case .delete: owner(.delete)
        default: break
        }
    }

    private func tile(_ entry: MenuEntry) {
        switch entry {
        case .play:
            let index = place?.resumes == true ? place?.index ?? 0 : 0
            Task {
                if playlist.kind == .music {
                    await services.player.play(rows.songs, source: playlist.name, playlistId: playlist.id)
                } else if let queue = await services.playlists.queue(playlist, at: index, item: place?.itemId) {
                    browser.play(queue)
                }
            }
        case .markWatched(let watched):
            Task {
                await catalog.setWatched(!watched, for: rows.compactMap(\.stand))
                await services.playlists.load()
            }
        case .favorite(let on): Task { await app.setFavorite(!on, playlist.id) }
        default: break
        }
    }

    private func progress(_ entry: MenuEntry) {
        let container = ProgressContainer.playlist(playlist.id)
        switch entry {
        case .startOverProgress:
            guard let first = rows.first else { return }
            Task {
                await catalog.startOver(container, first: first.itemId)
                if let queue = await services.playlists.queue(playlist, at: 0, item: first.itemId) {
                    browser.play(queue, from: 0)
                }
            }
        case .skipToNext:
            guard let place, rows.indices.contains(place.index) else { return }
            let next = rows.indices.contains(place.index + 1) ? rows[place.index + 1].itemId : nil
            Task { await catalog.skip(container, from: place.index, itemId: rows[place.index].itemId, next: next) }
        case .clearProgress: Task { await catalog.clearProgress(container) }
        default: break
        }
    }
}

/// A playlist tile's long-press menu, Play reading Resume while the replica keeps a place in it.
struct PlaylistTileMenu: ViewModifier {
    @Environment(Services.self) private var services
    @Environment(CatalogModel.self) private var catalog
    let playlist: Playlist
    let owner: (PlaylistMenu.Owner) -> Void
    @State private var entries: [PlaylistEntry] = []
    @State private var rows: [PlayOrderRow] = []
    @State private var place: ContainerPlace?
    @State private var reads = 0

    func body(content: Content) -> some View {
        content
            .contextMenu {
                PlaylistMenu(
                    playlist: playlist, entries: entries, rows: rows, place: place, tile: true, owner: owner)
            }
            .refreshingOnWatch(of: Set(rows.map(\.itemId)).union([playlist.id])) { reads += 1 }
            .task(id: "\(playlist.id)/\(playlist.modifiedAt)/\(reads)") {
                entries = await services.playlists.entries(of: playlist.id) ?? entries
                rows = await services.playlists.playOrder(of: playlist.id) ?? rows
                guard MenuSubject.playlist(playlist.kind).keepsProgress else { return }
                place = await catalog.keptPlace(in: .playlist(playlist.id), items: rows.map(\.itemId))
            }
    }
}
