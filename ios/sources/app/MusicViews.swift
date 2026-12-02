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
            // The 44pt targets overlap the rows around by 6pt, as the canvas draws them.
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
    @State private var tab = MusicTab.albums
    @State private var count = ""
    /// The albums, artists or songs the filters keep, and each tab's before any filter.
    @State private var shown: Int?
    @State private var totals: [MusicTab: Int] = [:]
    @State private var selection = Selection()
    @State private var reloader = Reloader()
    @State private var genres: [Genre] = []

    var body: some View {
        let list = tab.list
        let filters = list.map(app.filters) ?? .init()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TitleLine(title: LibraryTab.music.rawValue, count: caption(list, filters))
                ControlledTabs(
                    options: MusicTab.allCases.filter { $0 != .playlists || services.playlists.offersView(.music) },
                    title: \.rawValue, selection: $tab,
                    spec: list.map { ListSpec(list: $0, choices: genres.map(ListChoice.init), shown: shown ?? 0) })
                let onDevice = app.downloadedFilter
                let (genre, favorites) = (filters.pick, filters.on.contains(.favorites))
                switch tab {
                case .albums:
                    AlbumsGrid(
                        sort: MusicAlbumSort(app.sort(.albums)), reversed: app.reversed(.albums), genre: genre,
                        favorites: favorites, onDevice: onDevice, shown: $shown)
                case .artists: ArtistsList(genre: genre, favorites: favorites, onDevice: onDevice, shown: $shown)
                case .playlists: PlaylistsList(kind: .music, count: $count)
                case .songs:
                    SongsList(
                        sort: MusicSongSort(app.sort(.songs)), reversed: app.reversed(.songs), genre: genre,
                        favorites: favorites, onDevice: onDevice, shown: $shown)
                case .stations: StationsList(kind: .music, count: $count)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 20, bottom: 20, trailing: 20))
        }
        .environment(reloader)
        .task { genres = (try? await services.music.musicGenres()) ?? [] }
        .task(id: "\(tab.rawValue)/\(browser.revision)") {
            if tab.list != nil, let total = try? await services.music.total(tab) { totals[tab] = total }
        }
        .onChange(of: tab) { shown = nil }
        .pulling {
            if tab == .playlists { await services.playlists.load() } else { await reloader.action?() }
        }
        .collapsedTitle(LibraryTab.music.rawValue)
        .toolbar { BrowseToolbar() }
        .selecting(selection, selectKind)
    }

    private func caption(_ list: LibraryList?, _ filters: ListFilters) -> String {
        guard let list else { return count }
        guard let shown else { return "" }
        return list.count(shown, of: totals[tab] ?? shown, filtered: !filters.isEmpty, noun: false)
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
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    let sort: MusicAlbumSort
    var reversed = false
    let genre: Genre.ID?
    var favorites = false
    var onDevice: Set<UID>?
    @Binding var shown: Int?
    @State private var list: Pager<MusicAlbum>?

    var body: some View {
        VStack(spacing: 16) {
            if let list {
                if list.items.isEmpty && list.done {
                    EmptyNote(text: onDevice != nil ? "Nothing downloaded here yet." : "No music yet.")
                }
                LazyVGrid(columns: GridView.columns, spacing: 14) {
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
        .task(id: "\(sort.rawValue)/\(reversed)/\(genre?.description ?? "")/\(favorites)/\(onDevice?.count ?? -1)") {
            let (music, reversed, genre, favorites, onDevice) = (services.music, reversed, genre, favorites, onDevice)
            let next = Pager<MusicAlbum>(counted: { offset in
                try await music.albums(
                    sort: sort, reversed: reversed, genreId: genre, favorites: favorites, onDevice: onDevice,
                    offset: offset)
            })
            list = next
            await next.loadMore()
        }
        .task(id: browser.revision) { await list?.refresh() }
        .reloads { await list?.refresh(reporting: true) }
        .selectingAll(
            .init({ list }, id: \.id), token: "\(sort.rawValue)/\(reversed)/\(genre?.description ?? "")/\(favorites)"
        )
        .onChange(of: list?.total) { shown = list?.total }
        .onAppear { shown = list?.total }
    }
}

struct AlbumTile: View {
    @Environment(Browser.self) private var browser
    @Environment(Services.self) private var services
    let album: MusicAlbum
    /// The line under the title; the artist unless the page already says whose albums these are.
    var detail: String?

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
            Button("Play", systemImage: "play.fill") { play(shuffled: false) }.needsServer(.play, album.id)
            Button("Shuffle", systemImage: "shuffle") { play(shuffled: true) }.needsServer(.play, album.id)
            FavoriteMenuItem(id: album.id)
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
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    let genre: Genre.ID?
    var favorites = false
    var onDevice: Set<UID>?
    @Binding var shown: Int?
    @State private var list: Pager<MusicArtist>?

    var body: some View {
        LazyVStack(spacing: 4) {
            if let list {
                if list.items.isEmpty && list.done {
                    EmptyNote(text: onDevice != nil ? "Nothing downloaded here yet." : "No artists yet.")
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
                        FavoriteMenuItem(id: artist.id)
                    }
                    .selectable(artist.id)
                    .onAppear { if artist.id == list.items.last?.id { Task { await list.loadMore() } } }
                }
                if let error = list.error { ErrorNote(text: error) { Task { await list.loadMore() } } }
            } else {
                ProgressView().padding(40)
            }
        }
        .task(id: "\(genre?.description ?? "")/\(favorites)/\(onDevice?.count ?? -1)") {
            let (music, genre, favorites, onDevice) = (services.music, genre, favorites, onDevice)
            let next = Pager<MusicArtist>(counted: { offset in
                try await music.artists(genreId: genre, favorites: favorites, onDevice: onDevice, offset: offset)
            })
            list = next
            await next.loadMore()
            shown = list?.total
        }
        .task(id: browser.revision) { await list?.refresh() }
        .reloads { await list?.refresh(reporting: true) }
        .selectingAll(.init({ list }, id: \.id), token: "\(genre?.description ?? "")/\(favorites)")
        .onChange(of: list?.total) { shown = list?.total }
    }
}

struct SongsList: View {
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    let sort: MusicSongSort
    var reversed = false
    let genre: Genre.ID?
    var favorites = false
    var onDevice: Set<UID>?
    @Binding var shown: Int?
    @State private var list: Pager<MusicSong>?
    @State private var target: PlaylistTarget?

    var body: some View {
        LazyVStack(spacing: 2) {
            if let list {
                if list.items.isEmpty && list.done {
                    EmptyNote(text: onDevice != nil ? "Nothing downloaded here yet." : "No songs yet.")
                }
                ForEach(Array(list.items.enumerated()), id: \.element.id) { index, song in
                    SongRow(song: song, art: true, target: $target) {
                        Task { await services.player.play(list.items, from: index, source: "Songs") }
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
        .task(id: "\(sort.rawValue)/\(reversed)/\(genre?.description ?? "")/\(favorites)/\(onDevice?.count ?? -1)") {
            let (music, reversed, genre, favorites, onDevice) = (services.music, reversed, genre, favorites, onDevice)
            let next = Pager<MusicSong>(counted: { offset in
                try await music.songs(
                    sort: sort, reversed: reversed, genreId: genre, favorites: favorites, onDevice: onDevice,
                    offset: offset)
            })
            list = next
            await next.loadMore()
            shown = list?.total
        }
        .task(id: browser.revision) { await list?.refresh() }
        .reloads { await list?.refresh(reporting: true) }
        .selectingAll(
            .init({ list }, id: \.id), token: "\(sort.rawValue)/\(reversed)/\(genre?.description ?? "")/\(favorites)"
        )
        .onChange(of: list?.total) { shown = list?.total }
    }
}

struct SongRow: View {
    @Environment(AppModel.self) private var app
    @Environment(Services.self) private var services
    let song: MusicSong
    var number: Int?
    var art = false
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
            }
            .padding(.vertical, art ? 3 : 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(song.id)
        .contextMenu {
            SelectMenuItem(id: song.id)
            FavoriteMenuItem(id: song.id)
            AddToButtons(target: $target, itemIds: [song.id], kind: .music)
            DownloadMenu(.song(song))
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
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.error).multilineTextAlignment(.center)
            Button("Try again", action: retry).buttonStyle(SecondaryButtonStyle())
        }
        .padding(20)
        // Alone in a page's scroll view, the note sets its width and so the width of the page's background.
        .frame(maxWidth: .infinity)
    }
}
