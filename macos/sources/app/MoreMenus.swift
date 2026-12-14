import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Where Add to playlist and Add to station put what a menu is for.
struct AddTarget {
    var itemId: UID?
    var editionId: UID?
    var collectionId: UID?
    /// A playlist's entries, in place of itemId.
    var itemIds: [UID] = []
    let kind: PlaylistKind
}

extension PlaylistsModel {
    /// Adds the items, or else the item, or else the collection as one entry, to a playlist or a station's own.
    /// Whether it went in; a title of several editions without one chosen stops for the question.
    @discardableResult
    func add(item: UID?, edition: UID?, collection: UID?, items: [UID] = [], to playlistId: UID) async -> Bool {
        if !items.isEmpty { return await add(items, to: playlistId) }
        if let collection { return await add(collection: collection, to: playlistId) }
        if let item { return await add(item, to: playlistId, edition: edition) }
        return false
    }
}

/// What each row of a `MoreMenu` does where it is drawn; a row given no action is not drawn.
struct MenuActions {
    var play: (() -> Void)?
    /// What Play plays, which offline only a download can.
    var playId: UID?
    var markWatched: (() -> Void)?
    var favoriteId: UID?
    var download: DownloadTarget?
    var add: AddTarget?
    var choose: ((ForChoice) -> Void)?
    /// The rows that only run something: Start over, Dismiss, Watch together, Skip to next, Clear progress,
    /// each Go to and the owner's.
    var run: [MenuEntry: () -> Void] = [:]
    /// A playlist owner's own image, drawn after Rename.
    var setImage: (() -> Void)?
    var removeImage: (() -> Void)?
}

/// A More or right-click menu: the sections in order, a divider between two.
struct MenuSections: View {
    @Environment(AppModel.self) private var app
    let menu: MoreMenu
    let actions: MenuActions

    var body: some View {
        ForEach(Array(menu.sections.enumerated()), id: \.offset) { index, section in
            if index > 0 { Divider() }
            ForEach(section, id: \.self) { row($0) }
        }
    }

    @ViewBuilder private func row(_ entry: MenuEntry) -> some View {
        switch entry {
        case .audience(let menu):
            if let choose = actions.choose { ForSection(menu, choose: choose) }
        case .download:
            if let target = actions.download { DownloadMenu(target) }
        case .addToPlaylist, .addToStation: adding(entry)
        case .play, .markWatched, .favorite: tileRow(entry)
        default: running(entry)
        }
    }

    @ViewBuilder private func adding(_ entry: MenuEntry) -> some View {
        if let add = actions.add {
            if entry == .addToPlaylist {
                PlaylistMenu(
                    itemId: add.itemId, editionId: add.editionId, collectionId: add.collectionId,
                    itemIds: add.itemIds, kind: add.kind)
            } else {
                StationMenu(
                    itemId: add.itemId, editionId: add.editionId, collectionId: add.collectionId,
                    itemIds: add.itemIds, kind: add.kind)
            }
        }
    }

    @ViewBuilder private func tileRow(_ entry: MenuEntry) -> some View {
        switch entry {
        case .play:
            if let play = actions.play {
                Button(action: play) { MenuEntryLabel(entry) }.needsServer(.play, actions.playId)
            }
        case .favorite(let on):
            if let id = actions.favoriteId {
                Button {
                    Task { await app.setFavorite(!on, id) }
                } label: {
                    MenuEntryLabel(entry)
                }
            }
        default:
            if let markWatched = actions.markWatched { Button(action: markWatched) { MenuEntryLabel(entry) } }
        }
    }

    @ViewBuilder private func running(_ entry: MenuEntry) -> some View {
        if let action = actions.run[entry] {
            let button = Button(role: entry.destructive ? .destructive : nil, action: action) { MenuEntryLabel(entry) }
            if entry == .editRules { button.needsServer(.smartRules) } else { button }
        }
        if entry == .rename {
            if let setImage = actions.setImage { Button("Set image…", systemImage: "photo", action: setImage) }
            if let removeImage = actions.removeImage {
                Button("Remove image", systemImage: "photo.badge.minus", action: removeImage)
            }
        }
    }
}

/// More beside a details page's or container's other controls.
struct MoreButton<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SecondaryButtonStyle()).fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }
}

/// A movie's, show's, season's or episode's More; with `tile`, a tile's or row's right-click menu.
struct TitleMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    let item: Item
    var tile = false
    var here: Set<MenuGoTo> = []
    var editionId: UID?
    /// Details' own reading of a title in progress, which follows the edition chosen there.
    var inProgress: Bool?
    var together: WatchTogetherModel?
    /// Details start over in the edition and audio chosen there, and not at all while watching together;
    /// a tile from the start of the default.
    var startOver: (() -> Void)?
    /// Elsewhere than details: Play, as from inside a playlist or collection.
    var play: (() -> Void)?

    var body: some View {
        if let subject = MenuSubject(item.kind) { content(subject) }
    }

    @ViewBuilder
    private func content(_ subject: MenuSubject) -> some View {
        let catalog = model.catalog
        // A tile holds the item as it was listed; the catalog holds it as changed since.
        let current = catalog.item(item.id) ?? item
        let status = catalog.watchStatus(item.id)
        let group = item.kind == .show || item.kind == .season
        let inProgress = group ? false : self.inProgress ?? catalog.isInProgress(item.id)
        let resume = group ? catalog.containerPlay(item.id)?.resume == true : inProgress
        let menu = MoreMenu(
            subject: subject, adult: app.isAdult, inProgress: inProgress,
            downloads: app.downloads != nil, here: here, audience: model.forMark(of: current),
            tile: tile
                ? MenuTile(resume: resume, watched: status == .watched, favorite: app.favorites.contains(item.id))
                : nil,
            watchTogether: together?.canOpen == true)
        MenuSections(menu: menu, actions: actions(current, status: status))
    }

    private func actions(_ item: Item, status: WatchStatus) -> MenuActions {
        let catalog = model.catalog
        var actions = MenuActions(
            play: play ?? { browser.play(item, in: catalog) }, playId: item.id,
            markWatched: { Task { await model.setWatched(status.toggled, for: item) } }, favoriteId: item.id,
            download: .item(item, editionId: editionId),
            add: AddTarget(itemId: item.id, editionId: editionId, kind: PlaylistKind(holding: item.kind)),
            choose: { choice in Task { await model.choose(choice, for: item) } },
            run: [.dismiss: { Task { await model.dismiss(item) } }])
        actions.run[.startOver] = startOver ?? (tile ? { browser.play(item, in: catalog, from: 0) } : nil)
        if let together { actions.run[.watchTogether] = { Task { await together.open() } } }
        if item.kind != .show, let show = catalog.show(of: item) { actions.run[.goToShow] = { browser.open(show) } }
        if item.kind == .episode, let season = catalog.parent(of: item), season.kind == .season {
            actions.run[.goToSeason] = { browser.open(season) }
        }
        return actions
    }
}

/// A YouTube video's More; with `tile`, a tile's or row's right-click menu.
struct VideoMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let video: YouTubeVideo
    var tile = false
    var here: Set<MenuGoTo> = []
    var together: WatchTogetherModel?
    /// Its channel's mark; elsewhere than details, the one the window last read.
    var audience: Audience?
    var play: (() -> Void)?

    var body: some View {
        let menu = MoreMenu(
            subject: .video, adult: app.isAdult, inProgress: video.positionMs > 0, downloads: app.downloads != nil,
            here: here, audience: audience ?? browser.channelMarks[video.channelId],
            tile: tile
                ? MenuTile(
                    resume: video.positionMs > 0, watched: video.watched, favorite: app.favorites.contains(video.id))
                : nil,
            watchTogether: together?.canOpen == true)
        MenuSections(menu: menu, actions: actions)
    }

    private var actions: MenuActions {
        let item = Item(video: video)
        var actions = MenuActions(
            play: play ?? { browser.play(video) }, playId: video.id,
            markWatched: {
                Task {
                    await catalog.setWatched(!video.watched, for: item)
                    browser.revision += 1
                }
            }, favoriteId: video.id, download: .video(video), add: AddTarget(itemId: video.id, kind: .youtube),
            choose: { choice in setAudience(choice, channel: video.channelId, app: app, browser: browser) },
            run: [
                .dismiss: {
                    Task {
                        await catalog.dismiss(item)
                        browser.revision += 1
                    }
                },
                .goToChannel: { browser.open(.channel(video.channelId)) },
            ])
        if together?.inSync != true { actions.run[.startOver] = { browser.play(video, from: 0, together: together) } }
        if let together { actions.run[.watchTogether] = { Task { await together.open() } } }
        return actions
    }
}

/// Sets whom a channel, and so each of its videos, is for; a channel has no By rating.
@MainActor
func setAudience(_ choice: ForChoice, channel: UID, app: AppModel, browser: Browser) {
    guard let audience = choice.audience else { return }
    Task {
        do { try await app.youtubeModel?.setAudience(audience, channel: channel) } catch {
            app.live.say(error.localizedDescription)
        }
        browser.revision += 1
    }
}

/// A YouTube channel's More; with `tile`, its tile's right-click menu.
struct ChannelMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let channel: YouTubeChannel
    var tile = false
    var together: WatchTogetherModel?
    /// Play: its newest video.
    var play: (() -> Void)?

    var body: some View {
        let menu = MoreMenu(
            subject: .channel, adult: app.isAdult, downloads: app.downloads != nil,
            audience: channel.shownAudience.value1,
            tile: tile
                ? MenuTile(watched: channel.watchStatus == .watched, favorite: app.favorites.contains(channel.id))
                : nil,
            watchTogether: together?.canOpen == true)
        MenuSections(
            menu: menu,
            actions: MenuActions(
                play: play,
                markWatched: {
                    Task {
                        do {
                            try await app.youtubeModel?.setWatched(channel.watchStatus.toggled, channel: channel.id)
                        } catch {
                            app.live.say(error.localizedDescription)
                        }
                        browser.revision += 1
                    }
                }, favoriteId: channel.id, download: .channel(channel),
                add: AddTarget(itemId: channel.id, kind: .youtube),
                choose: { choice in setAudience(choice, channel: channel.id, app: app, browser: browser) },
                run: together.map { together in [.watchTogether: { Task { await together.open() } }] } ?? [:]))
    }
}

/// A song's, album's or artist's More; with `tile`, a tile's or song row's right-click menu.
struct MusicMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let subject: MenuSubject
    let id: UID
    let download: DownloadTarget
    var artistId: UID?
    var albumId: UID?
    var tile = false
    var here: Set<MenuGoTo> = []
    var play: (() -> Void)?

    var body: some View {
        let menu = MoreMenu(
            subject: subject, adult: app.isAdult, downloads: app.downloads != nil, here: here,
            tile: tile ? MenuTile(watched: nil, favorite: app.favorites.contains(id)) : nil)
        MenuSections(menu: menu, actions: actions)
    }

    private var actions: MenuActions {
        var actions = MenuActions(
            play: play, playId: id, favoriteId: id, download: download, add: AddTarget(itemId: id, kind: .music))
        if let artistId { actions.run[.goToArtist] = { browser.open(.artist(artistId)) } }
        if let albumId { actions.run[.goToAlbum] = { browser.open(.album(albumId)) } }
        return actions
    }
}

extension MusicMenu {
    init(song: MusicSong, tile: Bool = false, here: Set<MenuGoTo> = [], play: (() -> Void)?) {
        self.init(
            subject: .song, id: song.id, download: .song(song), artistId: song.artistId, albumId: song.albumId,
            tile: tile, here: here, play: play)
    }

    init(album: MusicAlbum, tile: Bool = false, here: Set<MenuGoTo> = [], play: (() -> Void)?) {
        self.init(
            subject: .album, id: album.id, download: .album(album), artistId: album.artistId, tile: tile, here: here,
            play: play)
    }

    init(artist: MusicArtist, tile: Bool = false, play: (() -> Void)?) {
        self.init(subject: .artist, id: artist.id, download: .artist(artist), tile: tile, play: play)
    }
}
