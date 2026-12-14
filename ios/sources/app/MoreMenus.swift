import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A More or long-press menu's sections in order, a divider between two; For is its own heading and choices.
struct MenuSections: View {
    let menu: MoreMenu
    /// What Download downloads, its row also Remove download once asked for.
    var download: DownloadTarget?
    /// What Play and Start over play, which offline play only from this device.
    var playId: UID?
    var choose: (ForChoice) -> Void = { _ in }
    let act: (MenuEntry) -> Void

    var body: some View {
        ForEach(Array(menu.sections.enumerated()), id: \.offset) { _, section in
            if case .audience(let menuFor) = section.first {
                ForSection(menuFor, choose: choose)
            } else {
                Section { ForEach(section, id: \.self, content: row) }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: MenuEntry) -> some View {
        switch entry {
        case .download:
            if let download { DownloadMenu(download) }
        case .play, .startOver, .startOverProgress:
            button(entry).needsServer(.play, playId)
        default:
            button(entry)
        }
    }

    private func button(_ entry: MenuEntry) -> some View {
        Button(role: entry.destructive ? .destructive : nil) {
            act(entry)
        } label: {
            MenuEntryLabel(entry)
        }
    }
}

/// The ellipsis button a control row ends with.
struct MoreButton<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button).buttonStyle(.icon)
        .accessibilityLabel("More")
    }
}

/// Where Add to playlist and Add to station open from a tile's menu: sheets on
/// the tab, since the tile that asked may be gone by the time one is answered.
@MainActor
@Observable
final class TitleMenuState {
    var target: PlaylistTarget?
}

extension View {
    func titleMenuHost() -> some View { modifier(TitleMenuHost()) }
}

private struct TitleMenuHost: ViewModifier {
    @State private var state = TitleMenuState()

    func body(content: Content) -> some View {
        content
            .environment(state)
            .addToPlaylist($state.target)
    }
}

/// The Add to sheet a menu opens: its page's own, else its tab's.
@MainActor
private struct AddTo {
    let page: Binding<PlaylistTarget?>?
    let tab: TitleMenuState?

    func open(_ ids: [UID], _ kind: PlaylistKind, station: Bool, editionId: UID? = nil, collectionId: UID? = nil) {
        let target = PlaylistTarget(
            itemIds: ids, kind: kind, editionId: editionId, collectionId: collectionId, station: station)
        if let page { page.wrappedValue = target } else { tab?.target = target }
    }
}

/// More, or a tile's long-press menu, for a movie, show, season or episode.
struct TitleMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(TitleMenuState.self) private var tab: TitleMenuState?
    let item: Item
    /// A tile's or row's menu, which leads with Play, the watch mark and the star.
    var tile = false
    var here: Set<MenuGoTo> = []
    var together: WatchTogetherModel?
    var editionId: UID?
    /// Details' Start over, with the audio chosen there; nil while it is not offered, as in sync.
    var startOver: (() -> Void)?
    var target: Binding<PlaylistTarget?>?
    /// Play on a playlist's or collection's row, which plays on through it.
    var play: (() -> Void)?

    var body: some View {
        if let subject = MenuSubject(item.kind) { content(subject) }
    }

    @ViewBuilder
    private func content(_ subject: MenuSubject) -> some View {
        let catalog = model.catalog
        // A tile holds the item as it was listed; the catalog holds it as changed since.
        let current = catalog.item(item.id) ?? item
        let single = item.kind == .movie || item.kind == .episode
        let inProgress = single && catalog.isInProgress(item.id) && (tile || startOver != nil)
        let menu = MoreMenu(
            subject: subject, adult: app.activeProfile?.kind == .adult, inProgress: inProgress,
            downloads: app.downloads != nil, here: here, audience: model.forMark(of: current),
            tile: tile
                ? MenuTile(
                    resume: single ? catalog.isInProgress(item.id) : catalog.containerPlay(item.id)?.resume == true,
                    watched: catalog.watchStatus(item.id) == .watched, favorite: app.favorites.contains(item.id))
                : nil,
            watchTogether: together.map { $0.current == nil && $0.invite == nil } ?? false)
        MenuSections(
            menu: menu, download: .item(item, editionId: editionId), playId: item.id,
            choose: { choice in Task { await model.choose(choice, for: current) } }, act: act)
    }

    private func act(_ entry: MenuEntry) {
        let catalog = model.catalog
        switch entry {
        case .play: (play ?? { browser.play(item, in: catalog) })()
        case .markWatched(let watched): Task { await model.setWatched(!watched, for: item) }
        case .favorite(let on): Task { await app.setFavorite(!on, item.id) }
        case .startOver: (startOver ?? { browser.play(item, in: catalog, from: 0) })()
        case .dismiss: Task { await model.dismiss(item) }
        case .watchTogether: Task { await together?.open() }
        case .goToShow, .goToSeason: goTo(entry, catalog)
        case .addToPlaylist, .addToStation:
            guard let kind = MenuSubject(item.kind)?.playlistKind else { return }
            AddTo(page: target, tab: tab).open([item.id], kind, station: entry == .addToStation, editionId: editionId)
        default: break
        }
    }

    /// An episode's show or season.
    private func goTo(_ entry: MenuEntry, _ catalog: Catalog) {
        let target = entry == .goToShow ? catalog.show(of: item) : item.parentId.flatMap(catalog.item)
        if let target { browser.open(target) }
    }
}

/// More, or a tile's long-press menu, for a YouTube video; For sets its channel's mark.
struct VideoMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @Environment(TitleMenuState.self) private var tab: TitleMenuState?
    let video: YouTubeVideo
    var tile = false
    var here: Set<MenuGoTo> = []
    var together: WatchTogetherModel?
    /// Its channel's mark; nil while unmarked, which is for adults.
    let audience: Audience?
    var target: Binding<PlaylistTarget?>?
    /// After a change the video's page or list reads again.
    var changed: (() -> Void)?
    /// Play on a playlist's row, which plays on through it.
    var play: (() -> Void)?

    var body: some View {
        let resumes = video.positionMs > 0
        let menu = MoreMenu(
            subject: .video, adult: app.activeProfile?.kind == .adult,
            inProgress: resumes && (tile || together?.inSync != true), downloads: app.downloads != nil, here: here,
            audience: audience,
            tile: tile
                ? MenuTile(resume: resumes, watched: video.watched, favorite: app.favorites.contains(video.id)) : nil,
            watchTogether: together.map { $0.current == nil && $0.invite == nil } ?? false)
        MenuSections(
            menu: menu, download: .video(video), playId: video.id,
            choose: { choice in
                guard let audience = choice.audience else { return }
                Task {
                    do { try await services.youtube.setAudience(audience, channel: video.channelId) } catch {
                        app.live.say(error.localizedDescription)
                    }
                    done()
                }
            }, act: act)
    }

    private func act(_ entry: MenuEntry) {
        let stand = Item(video: video)
        switch entry {
        case .play: if let play { play() } else { browser.play(stand, in: catalog.catalog) }
        case .markWatched(let watched):
            Task {
                await catalog.setWatched(!watched, for: stand)
                done()
            }
        case .favorite(let on): Task { await app.setFavorite(!on, video.id) }
        case .startOver: browser.play(stand, in: catalog.catalog, from: 0)
        case .dismiss:
            Task {
                await catalog.dismiss(stand)
                done()
            }
        case .watchTogether: Task { await together?.open() }
        case .goToChannel: browser.open(.channel(video.channelId))
        case .addToPlaylist, .addToStation:
            AddTo(page: target, tab: tab).open([video.id], .youtube, station: entry == .addToStation)
        default: break
        }
    }

    private func done() {
        if let changed { changed() } else { browser.revision += 1 }
    }
}

/// More, or a tile's long-press menu, for a YouTube channel.
struct ChannelMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @Environment(TitleMenuState.self) private var tab: TitleMenuState?
    let channel: YouTubeChannel
    var tile = false
    var together: WatchTogetherModel?
    var target: Binding<PlaylistTarget?>?
    var changed: (() -> Void)?

    var body: some View {
        let menu = MoreMenu(
            subject: .channel, adult: app.activeProfile?.kind == .adult, downloads: app.downloads != nil,
            audience: channel.audience?.value1,
            tile: tile
                ? MenuTile(watched: channel.watchStatus == .watched, favorite: app.favorites.contains(channel.id))
                : nil,
            watchTogether: together.map { $0.current == nil && $0.invite == nil } ?? false)
        MenuSections(
            menu: menu, download: .channel(channel), playId: channel.id,
            choose: { choice in
                guard let audience = choice.audience else { return }
                Task {
                    do { try await services.youtube.setAudience(audience, channel: channel.id) } catch {
                        app.live.say(error.localizedDescription)
                    }
                    done()
                }
            }, act: act)
    }

    private func act(_ entry: MenuEntry) {
        switch entry {
        case .play:
            Task {
                guard let newest = try? await services.youtube.channel(channel.id).videos.first else { return }
                browser.play(Item(video: newest), in: catalog.catalog)
            }
        case .markWatched(let watched):
            Task {
                do { try await services.youtube.setWatched(!watched, channel: channel.id) } catch {
                    app.live.say(error.localizedDescription)
                }
                done()
            }
        case .favorite(let on): Task { await app.setFavorite(!on, channel.id) }
        case .watchTogether: Task { await together?.open() }
        case .addToPlaylist, .addToStation:
            AddTo(page: target, tab: tab).open([channel.id], .youtube, station: entry == .addToStation)
        default: break
        }
    }

    private func done() {
        if let changed { changed() } else { browser.revision += 1 }
    }
}

/// A song's long-press menu: Play and the star, then Download, its artist and album, and Add to.
struct SongMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(TitleMenuState.self) private var tab: TitleMenuState?
    let song: MusicSong
    var here: Set<MenuGoTo> = []
    var target: Binding<PlaylistTarget?>?
    let play: () -> Void

    var body: some View {
        let menu = MoreMenu(
            subject: .song, adult: app.activeProfile?.kind == .adult, downloads: app.downloads != nil, here: here,
            tile: MenuTile(watched: nil, favorite: app.favorites.contains(song.id)))
        MenuSections(menu: menu, download: .song(song), playId: song.id, act: act)
    }

    private func act(_ entry: MenuEntry) {
        switch entry {
        case .play: play()
        case .favorite(let on): Task { await app.setFavorite(!on, song.id) }
        case .goToArtist: browser.open(.artist(song.artistId))
        case .goToAlbum: browser.open(.album(song.albumId))
        case .addToPlaylist, .addToStation:
            AddTo(page: target, tab: tab).open([song.id], .music, station: entry == .addToStation)
        default: break
        }
    }
}

/// More, or a tile's long-press menu, for an album or an artist.
struct MusicMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(TitleMenuState.self) private var tab: TitleMenuState?
    let id: UID
    /// The album's artist; nil for an artist.
    var artistId: UID?
    let download: DownloadTarget
    var tile = false
    var here: Set<MenuGoTo> = []
    var target: Binding<PlaylistTarget?>?
    let play: () -> Void

    var body: some View {
        let menu = MoreMenu(
            subject: artistId == nil ? .artist : .album, adult: app.activeProfile?.kind == .adult,
            downloads: app.downloads != nil, here: here,
            tile: tile ? MenuTile(watched: nil, favorite: app.favorites.contains(id)) : nil)
        MenuSections(menu: menu, download: download, playId: id, act: act)
    }

    private func act(_ entry: MenuEntry) {
        switch entry {
        case .play: play()
        case .favorite(let on): Task { await app.setFavorite(!on, id) }
        case .goToArtist: if let artistId { browser.open(.artist(artistId)) }
        case .addToPlaylist, .addToStation:
            AddTo(page: target, tab: tab).open([id], .music, station: entry == .addToStation)
        default: break
        }
    }
}
