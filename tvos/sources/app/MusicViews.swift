import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

extension AppModel {
    var musicModel: MusicModel? {
        guard let client, let sync, let activeProfile else { return nil }
        return MusicModel(client: client, replica: sync.replica, profileId: activeProfile.id)
    }
    var youTubeModel: YouTubeModel? {
        guard let client, let sync, let activeProfile else { return nil }
        return YouTubeModel(client: client, replica: sync.replica, queue: sync.queue, profileId: activeProfile.id)
    }
}

struct MusicScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(MusicPlayer.self) private var player
    @AppStorage(SavedTab.music) private var tab = MusicTab.albums
    @State private var board: MusicBoard?
    @State private var stations: [Station]?

    var body: some View {
        let musicCount = playlists.playlists(.music).count
        let filters = tab.list.map(app.filters) ?? .init()
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                ViewTabs(
                    options: MusicTab.tabs(playlists: playlists.offersView(.music)), label: \.title,
                    selection: $tab
                ) {
                    ListMenus(
                        caption: board?.caption(
                            tab, playlists: musicCount, stations: stations?.count, filtered: !filters.isEmpty) ?? "",
                        list: tab.list, choices: (board?.genres ?? []).map(ListChoice.init))
                }
                content
            }
            .padding(EdgeInsets(top: shellTop + 8, leading: 80, bottom: 60, trailing: 80))
        }
        .scrollClipDisabled()
        .task(id: "\(tab.rawValue)/\(sortKey)/\(filters.hashValue)") {
            // The tab is remembered per device, so an adult's Playlists may be what a kid finds.
            if !MusicTab.tabs(playlists: playlists.offersView(.music)).contains(tab) { tab = .albums }
            guard let model = app.musicModel else { return }
            let board = board ?? MusicBoard(music: model)
            if self.board == nil {
                self.board = board
                Task { await board.loadGenres() }
                Task { await playlists.load() }
            }
            await board.load(
                tab, sort: MusicAlbumSort(app.sort(.albums)), songSort: MusicSongSort(app.sort(.songs)),
                reversed: tab.list.map(app.reversed) ?? false,
                genre: filters.pick, favorites: filters.on.contains(.favorites))
        }
        .task(id: browser.returns) { await board?.refresh(tab) }
    }

    /// The sort of the tab in view, so a new one reloads it.
    private var sortKey: String { tab.list.map { "\(app.sort($0).rawValue)/\(app.reversed($0))" } ?? "" }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .albums:
            LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
                ForEach(board?.albums?.items ?? [], id: \.id) { AlbumTile(album: $0) }
            }
            .focusSection()
        case .artists:
            LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
                ForEach(board?.artists?.items ?? [], id: \.id) { ArtistTile(artist: $0) }
            }
            .focusSection()
        case .playlists: PlaylistTiles(kind: .music)
        case .stations: StationTiles(kind: .music, list: $stations)
        case .songs:
            let songs = board?.songs?.items ?? []
            LazyVStack(spacing: 8) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    TrackRow(song: song, detail: "\(song.artistName) · \(song.albumTitle)") {
                        // The queue is the whole list, so the pages not yet read are read first.
                        Task {
                            await board?.songs?.loadAll()
                            await player.play(board?.songs?.items ?? songs, from: index, source: "Songs")
                        }
                    }
                    .onAppear { if index >= songs.count - 8 { Task { await board?.songs?.loadMore() } } }
                }
            }
            .focusSection()
        }
    }
}

struct AlbumTile: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(MusicPlayer.self) private var player
    let album: MusicAlbum
    /// Under the title in place of the artist.
    var caption: String?

    var body: some View {
        Button {
            browser.open(.album(album.id))
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtBlock(id: album.id, placeholder: .album)
                VStack(alignment: .leading, spacing: 2) {
                    Text(album.title).font(.system(size: 28, weight: .semibold)).lineLimit(2, reservesSpace: true)
                    Text(caption ?? album.artistName).font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .buttonStyle(CardButtonStyle())
        .tileMenu(
            MoreMenu(
                subject: .album, adult: app.activeProfile?.kind == .adult, downloads: false,
                // An artist's own page captions its albums by year.
                here: caption == nil ? [] : [.artist],
                tile: MenuTile(watched: nil, favorite: app.favorites.contains(album.id))
            ).sections,
            adding: AddTarget(itemIds: [album.id], kind: .music)
        ) { entry in
            switch entry {
            case .play: play()
            case .favorite(let on): Task { await app.setFavorite(!on, album.id) }
            case .goToArtist: browser.open(.artist(album.artistId))
            default: break
            }
        }
    }

    private func play() {
        Task {
            guard let detail = try? await app.musicModel?.album(album.id) else { return }
            await player.play(detail.songs, source: album.title)
        }
    }
}

struct ArtistTile: View {
    @Environment(Browser.self) private var browser
    let artist: MusicArtist

    var body: some View {
        Button {
            browser.open(.artist(artist.id))
        } label: {
            VStack(spacing: 14) {
                ArtBlock(id: artist.id, radius: 130, placeholder: .artist).frame(width: 220)
                Text(artist.name).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                Text(artist.albumCount == 1 ? "1 album" : "\(artist.albumCount) albums").font(.system(size: 26))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CardButtonStyle())
    }
}

/// Marks the song that is playing.
struct BarsIcon: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach([14.0, 22.0, 10.0], id: \.self) { height in
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.amber).frame(width: 5, height: height)
            }
        }
        .frame(height: 24)
        .accessibilityHidden(true)
    }
}

/// A song: the row plays it; its star and More follow its length.
struct TrackRow: View {
    @Environment(MusicPlayer.self) private var player
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let song: MusicSong
    var number: Int?
    var detail: String?
    /// The pages it is on, whose Go to its More leaves out.
    var here: Set<MenuGoTo> = []
    let action: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Button(action: action) {
                TrackLine(
                    song: song, number: number, detail: detail,
                    playing: player.stream != nil && player.current?.id == song.id)
            }
            .buttonStyle(RowButtonStyle(radius: 14, scale: 1.02))
            FavoriteButton(id: song.id)
            MoreButton(
                menu: MoreMenu(
                    subject: .song, adult: app.activeProfile?.kind == .adult, downloads: false, here: here
                ).sections,
                adding: AddTarget(itemIds: [song.id], kind: .music)
            ) { entry in
                switch entry {
                case .goToArtist: browser.open(.artist(song.artistId))
                case .goToAlbum: browser.open(.album(song.albumId))
                default: break
                }
            }
        }
        .focusSection()
    }
}

private struct TrackLine: View {
    @Environment(\.isFocused) private var focused
    let song: MusicSong
    let number: Int?
    let detail: String?
    let playing: Bool

    var body: some View {
        HStack(spacing: 24) {
            Group {
                if playing {
                    BarsIcon()
                } else if let number {
                    Text("\(number)").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 30))
            .frame(width: 56, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.system(size: 32, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(playing && !focused ? AnyShapeStyle(Theme.amber) : AnyShapeStyle(.primary))
                if let detail { Text(detail).font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 20)
            Text(song.durationMs.map { Format.clock(seconds: Double($0) / 1000) } ?? "").font(.system(size: 30))
                .foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NowPlayingChip: View {
    @Environment(MusicPlayer.self) private var player
    @Environment(Browser.self) private var browser

    var body: some View {
        if let song = player.current {
            Button {
                browser.open(.nowPlaying)
            } label: {
                HStack(spacing: 16) {
                    ArtBlock(id: song.albumId, radius: 26, placeholder: .album).frame(width: 52)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(song.title).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                        Text(song.artistName).font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: 300, alignment: .leading)
                    BarsIcon()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.bar, in: .capsule)
                .modifier(FocusLift(scale: 1.05))
            }
            .buttonStyle(BareButtonStyle())
            .accessibilityLabel("Now playing: \(song.title), \(song.artistName)")
        }
    }
}

/// A page with no top bar keeps the chip where the bar would be, top left, in a band above the page while music
/// plays, so the chip never covers it. The band hides what a scroll view draws past its top.
struct ChipCorner: ViewModifier {
    @Environment(MusicPlayer.self) private var player
    var shown = true

    func body(content: Content) -> some View {
        // The page keeps its place in the tree as the band comes and goes, so it keeps its state and focus.
        VStack(alignment: .leading, spacing: 0) {
            if shown, player.current != nil {
                NowPlayingChip()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.ground.ignoresSafeArea())
                    .focusSection()
                    .zIndex(1)
            }
            content
        }
        .background(Theme.ground.ignoresSafeArea())
    }
}
