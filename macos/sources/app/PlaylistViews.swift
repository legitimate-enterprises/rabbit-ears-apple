import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Add to playlist in a menu; nothing for a kid, who only reads.
struct PlaylistMenu: View {
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    @Environment(Browser.self) private var browser
    var itemId: UID?
    /// The edition chosen on details, added without another question.
    var editionId: UID?
    var collectionId: UID?
    var itemIds: [UID] = []
    let kind: PlaylistKind

    var body: some View {
        if let playlists, playlists.adult {
            let lists = playlists.editable(kind)
            Menu {
                ForEach(lists, id: \.id) { list in
                    Button(list.name) {
                        Task {
                            await playlists.add(
                                item: itemId, edition: editionId, collection: collectionId, items: itemIds, to: list.id)
                        }
                    }
                }
                if !lists.isEmpty { Divider() }
                Button("New playlist…") {
                    browser.naming = PlaylistNameRequest(
                        kind: kind, itemId: itemId, editionId: editionId, collectionId: collectionId, itemIds: itemIds)
                }
            } label: {
                MenuEntryLabel(.addToPlaylist)
            }
        }
    }
}

extension View {
    /// Asks which edition when an add of a title of several came without one.
    func editionQuestion(_ playlists: PlaylistsModel?) -> some View {
        confirmationDialog(
            "Which edition?",
            isPresented: Binding(
                get: { playlists?.editionQuestion != nil }, set: { if !$0 { playlists?.editionQuestion = nil } }),
            titleVisibility: .visible, presenting: playlists?.editionQuestion
        ) { question in
            ForEach(question.editions, id: \.id) { edition in
                Button(Editions.label(edition)) { Task { await playlists?.answer(question, with: edition) } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct PlaylistGrid: View {
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(Browser.self) private var browser
    let kind: PlaylistKind

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if playlists.adult {
                Button {
                    browser.naming = PlaylistNameRequest(kind: kind)
                } label: {
                    Label("New playlist", systemImage: "plus")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            let lists = playlists.playlists(kind)
            if lists.isEmpty { Text("No playlists yet.").foregroundStyle(Theme.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 123), spacing: 14, alignment: .top)], spacing: 16) {
                ForEach(lists, id: \.id) { PlaylistTile(playlist: $0) }
            }
        }
        .task { await playlists.load() }
    }
}

struct PlaylistTile: View {
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    @Environment(CatalogModel.self) private var catalog: CatalogModel?
    let playlist: Playlist
    @State private var order: ContainerOrder?

    var body: some View {
        Button {
            browser.open(.playlist(playlist.id))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Art(
                    id: playlist.artItemId ?? playlist.id, aspect: playlist.aspect, url: playlist.imageUrl,
                    placeholder: .playlist,
                    badges: StatusBadges(
                        id: playlist.id, scope: .playlist, shared: playlist.isShared, smart: playlist.marksSmart)
                )
                .overlay(alignment: .topTrailing) { playlist.watchStatus.map { WatchDot(status: $0) } }
                Text(playlist.name).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                Text(PlaylistText.summary(playlist)).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                if let shared = playlist.sharedBy {
                    Text(shared).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { PlaylistMore(playlist: playlist, order: order, tile: true) }
        .task(id: "\(playlist.id)/\(browser.revision)") { await loadOrder() }
        .refreshingOnWatch(of: Set(order?.itemIds ?? []).union([playlist.id])) { await loadOrder() }
    }

    private func loadOrder() async {
        if let playlists, let catalog { order = await playlists.order(of: playlist, catalog: catalog, kept: true) }
    }
}

/// Play walks the server's play order, music in the music player and movies, episodes and videos in the
/// video player, from the profile's place in all but music.
struct PlaylistScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CatalogModel.self) private var catalog
    @Environment(MusicPlayer.self) private var music: MusicPlayer?
    @Environment(Browser.self) private var browser
    let id: UID
    @State private var entries: [PlaylistEntry]?
    @State private var order: ContainerOrder?
    @State private var together: WatchTogetherModel?

    var body: some View {
        if let playlist = playlists.playlists.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 18) {
                header(playlist)
                if let entries {
                    if entries.isEmpty {
                        Text("Nothing in this playlist yet.").foregroundStyle(Theme.secondary)
                    } else {
                        list(playlist, entries)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 18, leading: 22, bottom: 12, trailing: 22))
            .pageTitle(playlist.name)
            .task(id: "\(id)/\(browser.revision)") { await load(playlist) }
            // A smart playlist's rows may follow watch state; any other's place follows its items'.
            .rereadingOnWatch(playlist.marksSmart, naming: playlist.marksSmart ? [] : watchIds) { await load(playlist) }
            // Watch together plays the row Play would, outside the playlist's place.
            .watchTogether(itemId: playlist.kind == .music ? nil : order?.playItemId, model: $together) {
                position, session in
                player.play(playlist, at: order?.play.index ?? 0, from: position, together: session, in: catalog)
            }
        } else {
            ContentUnavailableView("Not available", systemImage: "questionmark.square.dashed")
        }
    }

    private var player: PlaylistPlayer {
        PlaylistPlayer(playlists: playlists, browser: browser, music: music, app: app)
    }

    /// The playlist and its rows' items, whose watch changes move its place.
    private var watchIds: Set<UID> { Set(order?.itemIds ?? []).union([id]) }

    private func load(_ playlist: Playlist) async {
        entries = await playlists.entries(of: id)
        order = await playlists.order(of: playlist, catalog: catalog)
    }

    private func header(_ playlist: Playlist) -> some View {
        HStack(alignment: .top, spacing: 24) {
            Art(
                id: playlist.artItemId ?? playlist.id, aspect: playlist.aspect, radius: 10, url: playlist.imageUrl,
                placeholder: .playlist,
                badges: StatusBadges(id: playlist.id, scope: .playlist, shared: playlist.isShared)
            )
            .frame(width: playlist.kind == .youtube ? 240 : 150)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(playlist.name).font(.system(size: 26, weight: .bold))
                    if playlist.smart == true { SmartBadge() }
                }
                Text(PlaylistText.summary(playlist)).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                if let shared = playlist.sharedBy {
                    Text(shared).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
                TogetherLobby(together: together)
                Flow {
                    // Music keeps no place, so its Play has no span.
                    let play = playlist.kind == .music ? nil : order?.play
                    ContainerPlayButtons(
                        label: play?.label ?? "Play", span: play?.span,
                        play: { player.play(playlist, at: play?.index ?? 0) },
                        shuffle: entries?.isEmpty == false ? { player.play(playlist, shuffled: true) } : nil,
                        together: together)
                    if let status = playlist.watchStatus {
                        WatchedButton(status: status) {
                            player.setWatched(status.toggled, playlist, catalog: catalog)
                        }
                    }
                    FavoriteButton(id: playlist.id)
                    MoreButton { PlaylistMore(playlist: playlist, order: order, together: together) }
                    TogetherControl(together: together)
                }
            }
        }
    }

    private func list(_ playlist: Playlist, _ entries: [PlaylistEntry]) -> some View {
        PlaylistEntryList(
            playlistId: id, entries: Binding(get: { entries }, set: { self.entries = $0 }),
            editable: playlists.adult && playlist.isEditable, numbered: true, current: order?.currentEntry
        ) { entry in
            if let start = order?.start(of: entry.id) { player.play(playlist, at: start) }
        }
    }
}

/// A playlist's or a station's entries in order, with reorder and remove
/// when editable; a show, album or collection is one row.
struct PlaylistEntryList: View {
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CatalogModel.self) private var catalog
    let playlistId: UID
    @Binding var entries: [PlaylistEntry]
    var editable = true
    /// A playlist numbers its rows, and marks the one its place is on.
    var numbered = false
    var current: UID?
    /// What a row's tap plays; a station's rows play nothing.
    var play: ((PlaylistEntry) -> Void)?

    var body: some View {
        List {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                Group {
                    if numbered {
                        NumberedRow(number: index + 1, current: entry.id == current) { row(entry) }
                    } else {
                        row(entry)
                    }
                }
                .contentShape(.rect)
                .onTapGesture { play?(entry) }
                .contextMenu {
                    menu(entry)
                    if editable {
                        Divider()
                        Button("Remove") { remove(entry) }
                    }
                }
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            .onMove(perform: editable ? { offsets, destination in move(offsets, destination) } : nil)
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }

    /// The row's right-click menu, as its tile's elsewhere, playing in the playlist where its rows play.
    @ViewBuilder private func menu(_ entry: PlaylistEntry) -> some View {
        // A station's rows play nothing from here, so their menus offer no Play.
        let playHere = play.map { play in { play(entry) } }
        if let item = entry.item {
            TitleMenu(item: item, tile: true, play: playHere)
        } else if let song = entry.song {
            MusicMenu(song: song, tile: true, play: playHere)
        } else if let album = entry.album {
            MusicMenu(album: album, tile: true, play: playHere)
        } else if let artist = entry.artist {
            MusicMenu(artist: artist, tile: true, play: playHere)
        } else if let video = entry.video {
            VideoMenu(video: video, tile: true, play: playHere)
        } else if let channel = entry.channel {
            ChannelMenu(channel: channel, tile: true, play: playHere)
        } else if let playHere {
            Button(action: playHere) { MenuEntryLabel(.play(resume: false)) }
        }
    }

    private func row(_ entry: PlaylistEntry) -> some View {
        let music = entry.song != nil || entry.album != nil || entry.artist != nil
        let video = entry.video != nil || entry.channel != nil
        let current = entry.id == current
        return HStack(spacing: 12) {
            Art(
                id: entry.artId, aspect: music ? 1 : video ? 16 / 9 : 2 / 3, radius: 4,
                collection: entry.kind == .collection,
                placeholder: entry.kind == .collection ? .collection : video ? .video : .playlist,
                badges: entry.song.map { StatusBadges(id: $0.id) }
            )
            .frame(width: video ? 64 : 36)
            .overlay(alignment: .topTrailing) { watchStatus(entry).map { WatchDot(status: $0) } }
            .overlay(alignment: .bottom) {
                if play != nil, let progress = progress(entry) { ProgressBar(value: progress) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(PlaylistText.title(entry)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(current ? Theme.amber : Theme.primary)
                Text(PlaylistText.detail(entry, catalog: catalog.catalog)).font(.system(size: 12))
                    .foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer()
            if entry.kind == .song || entry.kind == .episode || entry.kind == .video {
                Text(Format.clock(seconds: Double(entry.durationMs) / 1000)).monospacedDigit()
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            if let song = entry.song { SongStar(id: song.id) }
        }
    }

    /// The row's own watch mark, as a season's episodes show theirs.
    private func watchStatus(_ entry: PlaylistEntry) -> WatchStatus? {
        entry.video?.watchStatus ?? entry.channel?.watchStatus ?? catalog.catalog.watchStatus(entry)
    }

    private func progress(_ entry: PlaylistEntry) -> Double? {
        entry.video?.progress ?? catalog.catalog.resumeProgress(entry)
    }

    private func remove(_ entry: PlaylistEntry) {
        Task {
            await playlists.remove(entry)
            if let fresh = await playlists.entries(of: playlistId) { entries = fresh }
        }
    }

    /// The list shows the new order at once; the server then renumbers.
    private func move(_ offsets: IndexSet, _ destination: Int) {
        guard let from = offsets.first else { return }
        let current = entries
        var reordered = current
        reordered.move(fromOffsets: offsets, toOffset: destination)
        entries = reordered
        let entry = current[from]
        Task {
            await playlists.move(entry, to: reordered.firstIndex { $0.id == entry.id } ?? from)
            if let fresh = await playlists.entries(of: playlistId) { entries = fresh }
        }
    }
}
