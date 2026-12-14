import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The views a library screen switches between, above its filter chips.
struct ViewTabs<Option: Hashable>: View {
    let options: [Option]
    let title: (Option) -> String
    @Binding var selection: Option

    var body: some View {
        if options.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(options, id: \.self) { option in
                        let current = option == selection
                        Button {
                            selection = option
                        } label: {
                            Text(title(option)).font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(current ? Theme.amber : Theme.unselected)
                                .frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .padding(.horizontal, -20)
            // The 44pt targets overlap the rows around by 6pt.
            .padding(.vertical, -6)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("View")
        }
    }
}

struct MusicView: View {
    @Environment(AppModel.self) private var app
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @AppStorage(SavedTab.music) private var stored = MusicTab.albums
    @State private var board: MusicBoard?
    @State private var selection = Selection()
    @State private var reloader = Reloader()

    /// The stored pick is per device, so a tab this profile lacks reads as Albums.
    private var tab: MusicTab { tabs.contains(stored) ? stored : .albums }
    private var tabs: [MusicTab] { MusicTab.tabs(playlists: services.playlists.offersView(.music)) }

    var body: some View {
        let list = tab.list
        let filters = list.map(app.filters) ?? .init()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ControlledTabs(
                    options: tabs, title: \.title, selection: Binding(get: { tab }, set: { stored = $0 }),
                    spec: list.map {
                        ListSpec(list: $0, choices: (board?.genres ?? []).map(ListChoice.init), shown: shown ?? 0)
                    })
                let onDevice = app.downloadedFilter != nil
                switch tab {
                case .albums: AlbumsGrid(list: board?.albums, onDevice: onDevice, token: loadKey)
                case .artists: ArtistsList(list: board?.artists, onDevice: onDevice, token: loadKey)
                case .playlists: PlaylistsList(kind: .music)
                case .songs: SongsList(list: board?.songs, onDevice: onDevice, token: loadKey)
                case .stations: StationsList(kind: .music)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 20, bottom: 20, trailing: 20))
        }
        .environment(reloader)
        .task(id: loadKey) {
            let board = board ?? MusicBoard(music: services.music)
            if self.board == nil {
                self.board = board
                Task { await board.loadGenres() }
            }
            await board.load(
                tab, sort: MusicAlbumSort(app.sort(.albums)), songSort: MusicSongSort(app.sort(.songs)),
                reversed: list.map(app.reversed) ?? false, genre: filters.pick,
                favorites: filters.on.contains(.favorites), onDevice: app.downloadedFilter)
        }
        // A watch-state or library change refreshes the rows in place; the scroll position stays.
        .task(id: browser.revision) { await board?.refresh(tab) }
        .pulling {
            if tab == .playlists { await services.playlists.load() } else { await reloader.action?() }
        }
        .barTitle(LibraryTab.music.title)
        .selecting(selection, selectKind)
    }

    /// The albums, artists or songs the filters keep.
    private var shown: Int? {
        switch tab {
        case .albums: board?.albums?.total
        case .artists: board?.artists?.total
        case .songs: board?.songs?.total
        case .playlists, .stations: nil
        }
    }

    /// The tab and its sort and filters, so a new one reloads it.
    private var loadKey: String {
        let sort = tab.list.map { "\(app.sort($0).rawValue)/\(app.reversed($0))" } ?? ""
        let filters = tab.list.map(app.filters) ?? .init()
        return "\(tab.rawValue)/\(sort)/\(filters.hashValue)/\(app.downloadedFilter?.count ?? -1)"
    }

    private var selectKind: SelectKind? {
        switch tab {
        case .albums: .album
        case .artists: .artist
        case .songs: .song
        case .playlists, .stations: nil
        }
    }
}

struct AlbumsGrid: View {
    let list: Pager<MusicAlbum>?
    /// Only what is downloaded is listed.
    let onDevice: Bool
    /// What the list was read for; a new one ends a Select all.
    let token: String

    var body: some View {
        VStack(spacing: 16) {
            if let list {
                if list.items.isEmpty && list.done {
                    EmptyNote(text: onDevice ? "Nothing downloaded here yet." : "No music yet.")
                }
                ColumnGrid(.albums) {
                    ForEach(list.items, id: \.id) { album in
                        AlbumTile(album: album)
                            .selectable(album.id)
                            .onAppear { if album.id == list.items.last?.id { Task { await list.loadMore() } } }
                    }
                }
                if let error = list.error { ErrorNote(text: error) { Task { await list.loadMore() } } }
            } else {
                ProgressView().padding(40)
            }
        }
        .reloads { await list?.refresh(reporting: true) }
        .selectingAll(.init({ list }, id: \.id), token: token)
    }
}

struct AlbumTile: View {
    @Environment(Browser.self) private var browser
    @Environment(Services.self) private var services
    let album: MusicAlbum
    /// The line under the title; the artist unless the page already says whose albums these are.
    var detail: String?
    /// The pages its long-press menu is on, whose Go to it leaves out.
    var here: Set<MenuGoTo> = []

    var body: some View {
        Button {
            browser.open(.album(album.id))
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                ArtSquare(id: album.id, placeholder: .album)
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(detail ?? album.artistName).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(album.id)
        .contextMenu {
            SelectMenuItem(id: album.id)
            MusicMenu(id: album.id, artistId: album.artistId, download: .album(album), tile: true, here: here) {
                play(shuffled: false)
            }
        }
    }

    private func play(shuffled: Bool) {
        Task {
            guard let detail = try? await services.music.album(album.id) else { return }
            await services.player.play(detail.songs, source: album.title, shuffled: shuffled)
        }
    }
}

struct ArtistsList: View {
    @Environment(Browser.self) private var browser
    @Environment(Services.self) private var services
    let list: Pager<MusicArtist>?
    /// Only what is downloaded is listed.
    let onDevice: Bool
    /// What the list was read for; a new one ends a Select all.
    let token: String

    var body: some View {
        LazyVStack(spacing: 4) {
            if let list {
                if list.items.isEmpty && list.done {
                    EmptyNote(text: onDevice ? "Nothing downloaded here yet." : "No artists yet.")
                }
                ForEach(list.items, id: \.id) { artist in
                    Button {
                        browser.open(.artist(artist.id))
                    } label: {
                        HStack(spacing: 12) {
                            ArtSquare(id: artist.id, round: true, placeholder: .artist).frame(width: 48)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(artist.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                Text(artist.albumCount == 1 ? "1 album" : "\(artist.albumCount) albums")
                                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.secondary)
                        }
                        .padding(.vertical, 4)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .dimmedOffline(artist.id)
                    .contextMenu {
                        SelectMenuItem(id: artist.id)
                        MusicMenu(id: artist.id, download: .artist(artist), tile: true) { play(artist) }
                    }
                    .selectable(artist.id)
                    .onAppear { if artist.id == list.items.last?.id { Task { await list.loadMore() } } }
                }
                if let error = list.error { ErrorNote(text: error) { Task { await list.loadMore() } } }
            } else {
                ProgressView().padding(40)
            }
        }
        .reloads { await list?.refresh(reporting: true) }
        .selectingAll(.init({ list }, id: \.id), token: token)
    }

    private func play(_ artist: MusicArtist) {
        Task {
            guard let songs = try? await services.music.songs(byArtist: artist.id) else { return }
            await services.player.play(songs, source: artist.name)
        }
    }
}

struct SongsList: View {
    @Environment(Services.self) private var services
    let list: Pager<MusicSong>?
    /// Only what is downloaded is listed.
    let onDevice: Bool
    /// What the list was read for; a new one ends a Select all.
    let token: String
    @State private var target: PlaylistTarget?

    var body: some View {
        LazyVStack(spacing: 2) {
            if let list {
                if list.items.isEmpty && list.done {
                    EmptyNote(text: onDevice ? "Nothing downloaded here yet." : "No songs yet.")
                }
                ForEach(Array(list.items.enumerated()), id: \.element.id) { index, song in
                    SongRow(song: song, art: true, target: $target) {
                        // The queue is the whole list, so the pages not yet read are read first.
                        Task {
                            await list.loadAll()
                            await services.player.play(list.items, from: index, source: "Songs")
                        }
                    }
                    .selectable(song.id)
                    .onAppear { if song.id == list.items.last?.id { Task { await list.loadMore() } } }
                }
                if let error = list.error { ErrorNote(text: error) { Task { await list.loadMore() } } }
            } else {
                ProgressView().padding(40)
            }
        }
        .addToPlaylist($target)
        .reloads { await list?.refresh(reporting: true) }
        .selectingAll(.init({ list }, id: \.id), token: token)
    }
}

struct SongRow: View {
    @Environment(AppModel.self) private var app
    @Environment(Services.self) private var services
    let song: MusicSong
    var number: Int?
    var art = false
    /// The pages its long-press menu is on, whose Go to it leaves out.
    var here: Set<MenuGoTo> = []
    /// The playlist target the context menu's Add to playlist fills.
    @Binding var target: PlaylistTarget?
    let action: () -> Void

    var body: some View {
        let playing = services.player.current?.id == song.id
        Button {
            if !app.needsServer(.play, song.id) { action() }
        } label: {
            HStack(spacing: 12) {
                if let number {
                    Text("\(number)").font(.system(size: 15, weight: playing ? .bold : .regular)).monospacedDigit()
                        .foregroundStyle(playing ? Theme.amber : Theme.secondary).frame(width: 28)
                }
                if art {
                    ArtSquare(id: song.albumId, radius: 6, placeholder: .album, badges: StatusBadges(id: song.id))
                        .frame(width: 44)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(playing ? Theme.amber : Theme.primary)
                    if art {
                        Text("\(song.artistName) · \(song.albumTitle)").font(.system(size: 12))
                            .foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let ms = song.durationMs {
                    Text(Format.clock(seconds: Double(ms) / 1000)).font(.system(size: 15)).monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                }
                // Room for the star laid over the row, which is its own button.
                Color.clear.frame(width: 32, height: 1)
            }
            .padding(.vertical, art ? 3 : 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            FavoriteButton(id: song.id, side: 32).font(.system(size: 15)).buttonStyle(.plain)
                .foregroundStyle(Theme.secondary)
        }
        .dimmedOffline(song.id)
        .contextMenu {
            SelectMenuItem(id: song.id)
            SongMenu(song: song, here: here, target: $target, play: action)
        }
    }
}

struct EmptyNote: View {
    let text: String

    var body: some View {
        Text(text).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(40)
    }
}

struct ErrorNote: View {
    let text: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.red).multilineTextAlignment(.center)
            Button("Try Again", action: retry).buttonStyle(SecondaryButtonStyle())
        }
        .padding(20)
        // Alone in a page's scroll view, the note sets its width and so the width of the page's background.
        .frame(maxWidth: .infinity)
    }
}
