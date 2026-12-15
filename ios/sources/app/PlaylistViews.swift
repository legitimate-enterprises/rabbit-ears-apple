import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The profile's playlists of one kind and those shared with it.
struct PlaylistsList: View {
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    let kind: PlaylistKind
    @State private var naming = false
    @State private var name = ""
    @State private var renaming: Playlist?
    @State private var deleting: Playlist?
    @State private var sharing: Playlist?

    var body: some View {
        let playlists = services.playlists.playlists(kind)
        LazyVStack(spacing: 4) {
            if services.playlists.adult {
                Button {
                    naming = true
                } label: {
                    Label("New playlist", systemImage: "plus").font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.amber)
            }
            ForEach(playlists, id: \.id) { playlist in
                Button {
                    browser.open(.playlist(playlist.id))
                } label: {
                    HStack(spacing: 12) {
                        if playlist.imageUrl != nil || playlist.artItemId != nil {
                            ArtSquare(
                                id: playlist.artItemId ?? playlist.id, radius: 6, url: playlist.imageUrl,
                                placeholder: .playlist, badged: false
                            )
                            .frame(width: 48)
                        } else {
                            Image(systemName: PlaylistsList.symbol(kind))
                                .frame(width: 48, height: 48).background(Theme.raised, in: .rect(cornerRadius: 6))
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(playlist.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                StatusBadges(
                                    id: playlist.id, scope: .playlist, shared: playlist.isShared,
                                    smart: playlist.marksSmart, inline: true)
                            }
                            Text(PlaylistText.summary(playlist)).font(.system(size: 12))
                                .foregroundStyle(Theme.secondary)
                            if let shared = playlist.sharedBy {
                                Text(shared).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .modifier(
                    PlaylistTileMenu(playlist: playlist) { action in
                        switch action {
                        case .share: sharing = playlist
                        case .editRules: browser.smartRules = SmartRulesRequest(target: .playlist(playlist))
                        case .rename:
                            name = playlist.name
                            renaming = playlist
                        case .delete: deleting = playlist
                        }
                    })
            }
            if playlists.isEmpty { EmptyNote(text: "No playlists yet.") }
            if let error = services.playlists.error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.red) }
        }
        .task { await services.playlists.load() }
        .sheet(
            item: $sharing, onDismiss: { Task { await services.playlists.load() } },
            content: { PlaylistShareSheet(playlists: services.playlists, playlist: $0) }
        )
        .sheet(isPresented: $naming, onDismiss: browser.showSmartNext) {
            NewListSheet(
                title: "New playlist", smartTarget: { .newPlaylist(name: $0, kind: kind) },
                create: { _ = await services.playlists.create(name: $0, kind: kind) })
        }
        .alert("Rename playlist", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let renaming { Task { await services.playlists.rename(renaming, to: name) } }
                renaming = nil
            }
        }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let deleting { Task { await delete(deleting) } }
                deleting = nil
            }
        }
    }
}

extension PlaylistsList {
    static func symbol(_ kind: PlaylistKind) -> String {
        switch kind {
        case .music: "music.note.list"
        case .youtube: "play.rectangle.on.rectangle"
        case .movies, .tv: "list.and.film"
        case .unknown: "list.bullet"
        }
    }

    /// A playlist a station plays is refused; the alert says why.
    private func delete(_ playlist: Playlist) async {
        if await services.playlists.delete(playlist) == false { browser.alert = services.playlists.error }
    }
}

/// One playlist: a show or album is one row, and play goes through the
/// server's play order, a video playlist's from the profile's place in it.
struct PlaylistView: View {
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    let id: UID
    @State private var entries: [PlaylistEntry]?
    @State private var rows: [PlayOrderRow] = []
    @State private var place: ContainerPlace?
    @State private var editing = EditMode.inactive
    @State private var deleting = false
    @State private var sharing = false
    @State private var renaming = false
    @State private var name = ""
    @State private var imaging: ImageRequest?
    @State private var addTarget: PlaylistTarget?
    @State private var together: WatchTogetherModel?
    /// Rises for each watch change the playlist follows.
    @State private var reads = 0

    private var smart: Bool { services.playlists.playlists.first { $0.id == id }?.marksSmart == true }

    var body: some View {
        let playlist = services.playlists.playlists.first { $0.id == id }
        let editable = services.playlists.adult && playlist?.isEditable == true
        let play = ContainerPlay(place: place, titles: rows.titles)
        VStack(alignment: .leading, spacing: 12) {
            if let playlist {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text(playlist.name).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
                        if playlist.smart == true { SmartBadge() }
                    }
                    Text(PlaylistText.summary(playlist)).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    if let shared = playlist.sharedBy {
                        Text(shared).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    }
                }
                .padding(.horizontal, 16)
                if let entries, !entries.isEmpty, !rows.isEmpty {
                    controls(playlist, entries, play).padding(.horizontal, 16)
                }
                if let together { TogetherNotice(model: together).padding(.horizontal, 16) }
            }
            if let entries {
                if entries.isEmpty {
                    EmptyNote(text: "Nothing in this playlist yet.")
                } else {
                    list(entries, playlist, editable: editable)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
            Spacer(minLength: 0)
        }
        .background(Theme.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if editable { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
            if let playlist, playlist.isOwned {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Image", systemImage: "photo") {
                        ImageActions(
                            request: ImageRequest(playlist: playlist, profileId: services.playlists.profileId),
                            client: services.playlists.client, imaging: $imaging
                        ) { await services.playlists.load() }
                    }
                }
            }
        }
        .sheet(
            isPresented: $sharing, onDismiss: { Task { await services.playlists.load() } },
            content: {
                if let playlist { PlaylistShareSheet(playlists: services.playlists, playlist: playlist) }
            }
        )
        .imageSheet($imaging, playlists: services.playlists) { await services.playlists.load() }
        .addToPlaylist($addTarget)
        .environment(\.editMode, $editing)
        .alert("Rename playlist", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let playlist { Task { await services.playlists.rename(playlist, to: name) } } }
        }
        .confirmationDialog("Delete this playlist?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let playlist else { return }
                Task {
                    if await services.playlists.delete(playlist) {
                        dismiss()
                    } else {
                        browser.alert = services.playlists.error
                    }
                }
            }
        }
        .task(id: "\(id)/\(browser.revision)/\(reads)") {
            entries = await services.playlists.entries(of: id)
            rows = await services.playlists.playOrder(of: id) ?? rows
        }
        // A smart playlist's rows may follow watch state; any other's place follows its items'.
        .rereadingOnWatch(smart, naming: smart ? [] : Set(rows.map(\.itemId)).union([id])) { reads += 1 }
        .task(id: "\(id)/\(rows.map(\.itemId))/\(reads)") {
            guard playlist.map({ MenuSubject.playlist($0.kind).keepsProgress }) == true, !rows.isEmpty else {
                place = nil
                return
            }
            place = await catalog.place(in: .playlist(id), items: rows.map(\.itemId))
        }
        // Watch together plays the row Play would, outside the playlist's place.
        .together(
            on: playlist?.kind == .music ? nil : rows.indices.contains(play.index) ? rows[play.index].itemId : nil,
            $together
        ) {
            watch, ms in
            guard rows.indices.contains(play.index), let item = rows[play.index].stand else { return }
            browser.play(item, in: catalog.catalog, from: ms, together: watch)
        }
    }

    private func controls(_ playlist: Playlist, _ entries: [PlaylistEntry], _ play: ContainerPlay) -> some View {
        let shared = together.synced
        let video = playlist.kind != .music
        let status = WatchStatus(unwatched: playlist.unwatchedCount ?? 0, of: playlist.itemCount)
        return ControlRow(span: video ? play.span : nil, leading: true) {
            if together?.inLobby != true {
                PlayButton(label: together.playLabel(play.label), id: rows[play.index].itemId) {
                    if let shared {
                        Task { await shared.playTogether() }
                    } else {
                        self.play(playlist, row: play.index, shuffled: false)
                    }
                }
            }
        } icons: {
            ShuffleButton { self.play(playlist, row: 0, shuffled: true) }
            if video {
                WatchedButton(status: status) {
                    Task {
                        await catalog.setWatched(status.toggled, for: rows.compactMap(\.stand))
                        await services.playlists.load()
                    }
                }
            }
            FavoriteButton(id: playlist.id).buttonStyle(.icon)
            MoreButton {
                PlaylistMenu(
                    playlist: playlist, entries: entries, rows: rows, place: place, together: together,
                    target: $addTarget, owner: owner)
            }
        }
    }

    private func owner(_ action: PlaylistMenu.Owner) {
        guard let playlist = services.playlists.playlists.first(where: { $0.id == id }) else { return }
        switch action {
        case .share: sharing = true
        case .editRules: browser.smartRules = SmartRulesRequest(target: .playlist(playlist))
        case .rename:
            name = playlist.name
            renaming = true
        case .delete: deleting = true
        }
    }

    private func list(_ entries: [PlaylistEntry], _ playlist: Playlist?, editable: Bool) -> some View {
        List {
            PlaylistEntryRows(
                playlistId: id, entries: entries, editable: editable, current: rows.entry(at: place?.current),
                numbered: true, changed: { self.entries = $0 },
                play: { entry in
                    if let playlist, let row = rows.firstRow(of: entry.id) { play(playlist, row: row, shuffled: false) }
                })
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .pulling {
            async let playlists: Void = services.playlists.load()
            self.entries = await services.playlists.entries(of: id) ?? self.entries
            rows = await services.playlists.playOrder(of: id) ?? rows
            await playlists
        }
    }

    /// From play-order row `row`; a video playlist plays in its queue, so finishing a row moves the place.
    private func play(_ playlist: Playlist, row: Int, shuffled: Bool) {
        Task {
            if playlist.kind == .music {
                guard let start = rows.start(of: rows[row].entryId) else { return }
                await services.player.play(
                    rows.songs, from: shuffled ? 0 : start, source: playlist.name, playlistId: id, shuffled: shuffled)
            } else if shuffled {
                browser.shuffle(rows.compactMap(\.stand), downloads: app.downloads, profile: catalog.profileId)
            } else if let queue = await services.playlists.queue(playlist, at: row, item: rows[row].itemId) {
                browser.play(queue)
            }
        }
    }
}
