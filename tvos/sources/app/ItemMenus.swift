import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A movie's, show's, season's or episode's More and long-press menu, the same on its details and its tiles; Apple
/// TV has no downloads.
@MainActor
struct TitleMenu {
    let model: CatalogModel
    let app: AppModel
    let browser: Browser
    let item: Item

    /// - Parameters:
    ///   - tile: a tile's own first section.
    ///   - inProgress: overrides whether Start over and Dismiss show, as while watching together.
    func menu(
        tile: Bool = false, here: Set<MenuGoTo> = [], inProgress: Bool? = nil, together: Bool = false
    ) -> [[MenuEntry]] {
        let catalog = model.catalog
        guard let subject = MenuSubject(item.kind) else { return [] }
        return MoreMenu(
            subject: subject, adult: app.activeProfile?.kind == .adult,
            inProgress: inProgress ?? catalog.isInProgress(item.id), downloads: false, here: here,
            audience: model.forMark(of: item),
            tile: tile
                ? MenuTile(
                    resume: item.kind == .movie || item.kind == .episode
                        ? catalog.isInProgress(item.id) : catalog.containerPlay(item.id)?.resume == true,
                    watched: catalog.watchStatus(item.id) == .watched, favorite: app.favorites.contains(item.id))
                : nil,
            watchTogether: together
        ).sections
    }

    /// An item of a kind this client does not know has no menu to add it from.
    var adding: AddTarget {
        AddTarget(itemIds: [item.id], kind: MenuSubject(item.kind)?.playlistKind ?? .unknown(item.kind.rawValue))
    }

    func choose(_ choice: ForChoice) { Task { await model.choose(choice, for: item) } }

    /// `startOver` replaces playing from the start, as details do in their chosen edition.
    func perform(_ entry: MenuEntry, together: WatchTogetherModel? = nil, startOver: (() -> Void)? = nil) {
        let catalog = model.catalog
        switch entry {
        case .play: browser.play(item, in: catalog)
        case .markWatched(let watched): Task { await model.setWatched(!watched, for: item) }
        case .favorite(let on): Task { await app.setFavorite(!on, item.id) }
        case .startOver: (startOver ?? { browser.play(item, in: catalog, from: 0) })()
        case .dismiss: Task { await model.dismiss(item) }
        case .watchTogether: Task { await together?.open() }
        case .goToShow, .goToSeason: goTo(entry)
        default: break
        }
    }

    private func goTo(_ entry: MenuEntry) {
        let catalog = model.catalog
        let target = entry == .goToShow ? catalog.show(of: item) : catalog.parent(of: item)
        if let target, target.kind == (entry == .goToShow ? .show : .season) { browser.open(target) }
    }
}

extension View {
    /// A title tile's long-press menu.
    func titleMenu(_ menu: TitleMenu, here: Set<MenuGoTo> = [], details: (() -> Void)? = nil) -> some View {
        tileMenu(
            menu.menu(tile: true, here: here), adding: menu.adding, details: details, choose: menu.choose,
            perform: { menu.perform($0) })
    }
}

/// A video's More and long-press menu.
@MainActor
struct VideoMenu {
    let model: CatalogModel
    let app: AppModel
    let browser: Browser
    let video: YouTubeVideo
    /// Its channel's mark, which For shows; nil where it is not known, as on a tile, which leaves For to details.
    var audience: Audience?
    /// Called once a mark or star has changed, so the page reads the video again.
    var changed: () -> Void = {}

    func menu(
        tile: Bool = false, here: Set<MenuGoTo> = [], inProgress: Bool? = nil, together: Bool = false
    ) -> [[MenuEntry]] {
        let menu = MoreMenu(
            subject: .video, adult: app.activeProfile?.kind == .adult,
            inProgress: inProgress ?? (video.positionMs > 0), downloads: false, here: here, audience: audience,
            tile: tile
                ? MenuTile(
                    resume: video.positionMs > 0, watched: video.watched, favorite: app.favorites.contains(video.id))
                : nil,
            watchTogether: together)
        // Without For where the mark it would check is not known.
        return menu.sections.filter { section in
            if case .audience = section.first { audience != nil } else { true }
        }
    }

    var adding: AddTarget { AddTarget(itemIds: [video.id], kind: .youtube) }

    func choose(_ choice: ForChoice) {
        guard let audience = choice.audience else { return }
        Task {
            do { try await app.youTubeModel?.setAudience(audience, channel: video.channelId) } catch {
                app.live.say(error.localizedDescription)
            }
            changed()
        }
    }

    func perform(_ entry: MenuEntry, together: WatchTogetherModel? = nil) {
        switch entry {
        case .play: browser.play(video)
        case .markWatched(let watched):
            Task {
                await model.setWatched(!watched, for: Item(video: video))
                browser.changed()
                changed()
            }
        case .favorite(let on): Task { await app.setFavorite(!on, video.id) }
        case .startOver: browser.play(video, from: 0, together: together)
        case .dismiss:
            Task {
                await model.dismiss(Item(video: video))
                browser.changed()
                changed()
            }
        case .watchTogether: Task { await together?.open() }
        case .goToChannel: browser.open(.channel(video.channelId))
        default: break
        }
    }
}

extension View {
    /// A video tile's long-press menu.
    func videoMenu(_ menu: VideoMenu, here: Set<MenuGoTo> = []) -> some View {
        tileMenu(
            menu.menu(tile: true, here: here), adding: menu.adding, choose: menu.choose,
            perform: { menu.perform($0) })
    }
}
