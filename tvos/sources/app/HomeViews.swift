import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct HomeView: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @State private var home = HomeModel()

    var body: some View {
        let hero = home.rows.first { $0.kind == .continueWatching }.flatMap { HomeHero($0.resumables) }
        ScrollView {
            VStack(alignment: .leading, spacing: 56) {
                if home.loaded && home.rows.isEmpty {
                    Text("Nothing here yet.").font(.system(size: 34)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(.top, 200)
                }
                ForEach(home.rows, id: \.key) { row($0) }
            }
            .padding(.top, shellTop - 20)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .top) {
                if let hero {
                    HeroTile.art(hero.hero, model.catalog)
                        .frame(height: 760)
                        .clipped()
                        .overlay(
                            LinearGradient(
                                colors: [.black.opacity(0.55), .black.opacity(0.1)], startPoint: .leading,
                                endPoint: .trailing)
                        )
                        .overlay(
                            LinearGradient(colors: [.clear, Theme.ground], startPoint: .center, endPoint: .bottom)
                        )
                        .opacity(0.8)
                        .accessibilityHidden(true)
                }
            }
        }
        .scrollClipDisabled()
        // Again when a player closes, so a video just finished leaves.
        .reloadingHome(home, with: model, also: browser.returns - browser.watchedReturns)
        .onChange(of: home.settled, initial: true) { _, ready in
            if ready { app.launching.handOff() }
        }
        .task(id: shelf) {
            guard let shelf else { return }
            await TopShelfStore.shared.publish(shelf) { await app.artwork?.data($0, $1) }
        }
    }

    /// The Top Shelf's rows, once Home has rows to show or knows it has none.
    private var shelf: TopShelfSnapshot? {
        guard home.loaded || !home.rows.isEmpty, let profile = app.activeProfile, profile.id == model.profileId
        else { return nil }
        return TopShelf.snapshot(home.rows, model.catalog, profile: profile)
    }

    @ViewBuilder
    private func row(_ row: HomeRow) -> some View {
        switch row.kind {
        case .continueWatching:
            if let hero = HomeHero(row.resumables) {
                HeroTile(entry: hero.hero, container: row.container(of: hero.hero.itemId))
                VideoShelf(title: "Also in progress", entries: hero.alsoInProgress)
            }
        case .nextUp:
            VideoShelf(title: HomeRowSetting.KindPayload.nextUp.label, entries: row.resumables, plays: true, row: row)
        case .onNow: OnNowShelf(list: row.stations)
        case .occasion:
            if let occasion = row.occasion {
                Shelf(
                    title: occasion.rowTitle, items: row.items, wide: false,
                    seeAll: (occasion.name, { browser.open(.occasion(occasion)) }))
            }
        case .recentlyAdded: Shelf(title: HomeRowSetting.KindPayload.recentlyAdded.label, items: row.items, wide: false)
        case .newVideos:
            VideoShelf(title: HomeRowSetting.KindPayload.newVideos.label, entries: row.videos.map(Resumable.video))
        case .unknown: EmptyView()
        }
    }
}

struct HeroTile: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CollectionsModel.self) private var collections
    let entry: Resumable
    /// The playlist or collection Resume plays it in.
    var container: HomeEntry?

    var body: some View {
        let catalog = model.catalog
        VStack(alignment: .leading, spacing: 0) {
            Text("Continue watching").font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Text(entry.title(catalog)).font(.system(size: 88, weight: .bold)).lineLimit(1).padding(.top, 8)
            Text(entry.line(catalog)).font(.system(size: 34)).foregroundStyle(Theme.synopsis)
            if let progress = entry.progress(catalog) {
                ProgressBar(value: progress).frame(width: 520).padding(.top, 26)
            }
            if let line = container?.containerLine {
                Text(line).font(.system(size: 30)).foregroundStyle(Theme.secondary).lineLimit(1).padding(.top, 22)
            }
            HStack(spacing: 24) {
                resume
                    .buttonStyle(TVButtonStyle(primary: true))
                Button("Details") {
                    browser.open(Route(details: entry))
                }
                .buttonStyle(TVButtonStyle())
            }
            .padding(.top, 34)
        }
        .padding(.horizontal, 80)
        .focusSection()
    }

    @ViewBuilder
    private var resume: some View {
        let button = Button {
            if let container {
                Task {
                    if let queue = await container.queue(playlists: playlists, collections: collections) {
                        browser.play(queue)
                    } else {
                        play()
                    }
                }
            } else {
                play()
            }
        } label: {
            Label("Resume", systemImage: "play.fill")
        }
        switch entry {
        case .item(let item): button.titleMenu(TitleMenu(model: model, app: app, browser: browser, item: item))
        case .video(let video): button.videoMenu(VideoMenu(model: model, app: app, browser: browser, video: video))
        }
    }

    private func play() {
        switch entry {
        case .item(let item): browser.play(item, in: model.catalog)
        case .video(let video): browser.play(video)
        }
    }

    static func art(_ entry: Resumable, _ catalog: Catalog) -> ArtImage {
        switch entry {
        case .item(let item): ArtImage(item: catalog.show(of: item) ?? item, kind: .backdrop)
        case .video(let video): ArtImage(id: video.id, kind: .poster, placeholder: .video)
        }
    }
}

struct Shelf: View {
    let title: String
    let items: [Item]
    let wide: Bool
    /// The name of what the shelf shows part of, and the way to its whole list: a last tile.
    var seeAll: (name: String, open: () -> Void)?

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 24) {
                Text(title).font(.system(size: 34, weight: .bold)).padding(.horizontal, 80)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 40) {
                        ForEach(items) { Tile(item: $0, wide: wide).frame(width: wide ? 380 : 220) }
                        if let seeAll {
                            Button(action: seeAll.open) {
                                Text("See all").font(.system(size: 28, weight: .semibold))
                                    .frame(width: wide ? 380 : 220, height: wide ? 214 : 330)
                            }
                            .buttonStyle(CardButtonStyle())
                            .accessibilityLabel("See all \(seeAll.name)")
                        }
                    }
                    .padding(.vertical, 20)
                }
                .contentMargins(.horizontal, 80, for: .scrollContent)
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }
}

/// Wide tiles of titles and videos together.
struct VideoShelf: View {
    let title: String
    let entries: [Resumable]
    /// A tile plays its title instead of opening it.
    var plays = false
    /// Home's row the entries are from, whose playlist or collection a tile plays its title in.
    var row: HomeRow?

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 24) {
                Text(title).font(.system(size: 34, weight: .bold)).padding(.horizontal, 80)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 40) {
                        ForEach(entries) { entry in
                            switch entry {
                            case .item(let item):
                                Tile(item: item, wide: true, plays: plays, container: row?.container(of: item.id))
                                    .frame(width: 380)
                            case .video(let video):
                                VideoTile(video: video, container: row?.container(of: video.id)).frame(width: 380)
                            }
                        }
                    }
                    .padding(.vertical, 20)
                }
                .contentMargins(.horizontal, 80, for: .scrollContent)
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }
}

struct Tile: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CollectionsModel.self) private var collections
    let item: Item
    var wide = false
    /// Plays at once, with a play arrow over the art; the long-press menu goes to the details.
    var plays = false
    /// Next up's playlist or collection, which it plays in and whose line replaces the show's.
    var container: HomeEntry?
    /// A collection's current movie: an amber play glyph, an amber title and a faint amber band.
    var current = false
    /// Its menu's Play: in its collection, in place of alone.
    var play: (() -> Void)?

    var body: some View {
        let catalog = model.catalog
        let menu = TitleMenu(model: model, app: app, browser: browser, item: item)
        // A show's status walks every episode under it; once per render.
        let status = catalog.watchStatus(item.id)
        Button {
            if plays { playNow() } else { browser.open(item) }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtBlock(item: item, aspect: wide ? 16 / 9 : 2 / 3)
                    .overlay(alignment: .topTrailing) { WatchDot(status: status) }
                    .overlay(alignment: .topLeading) {
                        if current {
                            Image(systemName: "play.fill").font(.system(size: 26, weight: .bold))
                                .foregroundStyle(Theme.amber).padding(16).accessibilityLabel("Current")
                        }
                    }
                    .overlay { if plays { PlayBadge(size: 72) } }
                    .overlay(alignment: .bottom) {
                        if let progress = catalog.resumeProgress(item.id) { ProgressBar(value: progress).padding(14) }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Catalog.title(item)).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(current ? AnyShapeStyle(Theme.amber) : AnyShapeStyle(.primary))
                    Text(container?.containerLine ?? Format.subline(item, catalog)).font(.system(size: 26))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .background(current ? Theme.amber.opacity(0.08) : .clear, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(CardButtonStyle())
        .labeled(plays ? EpisodeText.playLabel(item, catalog) : nil)
        .tileMenu(
            menu.menu(tile: true), adding: menu.adding, details: plays ? { browser.open(item) } : nil,
            choose: menu.choose
        ) { entry in
            if case .play = entry {
                if let play { play() } else { playNow() }
            } else {
                menu.perform(entry)
            }
        }
    }

    /// In Next up's playlist or collection while it has one.
    private func playNow() {
        guard let container else {
            browser.play(item, in: model.catalog)
            return
        }
        Task {
            if let queue = await container.queue(playlists: playlists, collections: collections) {
                browser.play(queue)
            } else {
                browser.play(item, in: model.catalog)
            }
        }
    }
}

extension HomeRow {
    /// The entry that plays `id` in a playlist or collection; nil when it plays alone.
    func container(of id: UID) -> HomeEntry? {
        entries.first { ($0.item?.id ?? $0.video?.id) == id && $0.containerLine != nil }
    }
}
