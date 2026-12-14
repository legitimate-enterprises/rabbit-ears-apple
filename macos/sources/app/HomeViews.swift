import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct HomeView: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @State private var home = HomeModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if home.loaded && home.rows.isEmpty {
                    Text("Nothing here yet.").foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(60)
                }
                ForEach(home.rows, id: \.key) { row($0) }
            }
            .padding(EdgeInsets(top: 34, leading: 22, bottom: 24, trailing: 22))
        }
        .reloadingHome(home, with: model, also: browser.revision - browser.watchedRises)
        .onChange(of: home.settled, initial: true) { _, ready in
            if ready { app.launching.handOff() }
        }
    }

    @ViewBuilder
    private func row(_ row: HomeRow) -> some View {
        switch row.kind {
        case .continueWatching:
            if let hero = HomeHero(row.resumables) {
                let home = row.entry(of: hero.hero)
                if hero.alsoInProgress.isEmpty {
                    HeroTile(entry: hero.hero, home: home, wide: true)
                } else {
                    // Beside the hero while a row there has room for its title, otherwise under it.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 18) {
                            HeroTile(entry: hero.hero, home: home, wide: false)
                            AlsoInProgress(row: row, entries: hero.alsoInProgress).frame(minWidth: 240, maxWidth: 320)
                        }
                        VStack(alignment: .leading, spacing: 18) {
                            HeroTile(entry: hero.hero, home: home, wide: true)
                            AlsoInProgress(row: row, entries: hero.alsoInProgress)
                        }
                    }
                }
            }
        case .nextUp: NextUpStrip(entries: row.entries)
        case .onNow: OnNowStrip(list: row.stations)
        case .occasion:
            if let occasion = row.occasion {
                Strip(
                    title: occasion.rowTitle, items: row.items, wide: false,
                    seeAll: (occasion.name, { browser.open(.occasion(occasion)) }))
            }
        case .recentlyAdded: Strip(title: HomeRowSetting.KindPayload.recentlyAdded.label, items: row.items, wide: false)
        case .newVideos: VideoStrip(title: HomeRowSetting.KindPayload.newVideos.label, videos: row.videos)
        case .unknown: EmptyView()
        }
    }
}

extension HomeRow {
    /// The entry a Continue watching title or video came from, which says the container it plays in.
    func entry(of resumable: Resumable) -> HomeEntry? {
        entries.first { ($0.video?.id ?? $0.item?.id) == resumable.itemId }
    }
}

extension Browser {
    /// Plays a Home title inside the playlist or collection its entry names, else as `alone` plays it.
    func play(
        _ entry: HomeEntry?, playlists: PlaylistsModel?, collections: CollectionsModel?, alone: @escaping () -> Void
    ) {
        guard let entry, entry.containerLine != nil, let playlists, let collections else { return alone() }
        Task {
            if let queue = await entry.queue(playlists: playlists, collections: collections) {
                play(queue)
            } else {
                alone()
            }
        }
    }
}

private struct AlsoInProgress: View {
    let row: HomeRow
    let entries: [Resumable]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Also in progress").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondary)
            ForEach(entries.prefix(3)) { entry in
                switch entry {
                case .item(let item): InProgressRow(item: item, home: row.entry(of: entry))
                case .video(let video): InProgressVideoRow(video: video, home: row.entry(of: entry))
                }
            }
        }
    }
}

struct HeroTile: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    @Environment(CollectionsModel.self) private var collections: CollectionsModel?
    let entry: Resumable
    /// Where it came from on Home: a playlist or collection it plays in.
    var home: HomeEntry?
    let wide: Bool

    var body: some View {
        let catalog = model.catalog
        VStack(alignment: .leading, spacing: 6) {
            Spacer()
            Text("Continue watching").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Text(entry.title(catalog)).font(.system(size: 26, weight: .bold))
            Text(entry.line(catalog)).font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(hex: Palette.heroLine))
            if let line = home?.containerLine {
                Text(line).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.primary).lineLimit(1)
            }
            HStack(spacing: 10) {
                Button(action: resume) {
                    Label("Resume", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle(height: 30))
                .needsServer(.play, entry.itemId)
                Button("Details") {
                    browser.open(Route(details: entry))
                }
                .buttonStyle(SecondaryButtonStyle(height: 30))
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: wide ? nil : 560, height: 250, alignment: .leading)
        .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)
        .background {
            art(catalog)
                .overlay(
                    LinearGradient(
                        colors: [.black.opacity(0.85), .black.opacity(0.2)], startPoint: .leading, endPoint: .trailing)
                )
                .overlay(alignment: .bottom) {
                    if let progress = entry.progress(catalog) { ProgressBar(value: progress, height: 4) }
                }
                .clipShape(.rect(cornerRadius: 10))
        }
        .contextMenu {
            switch entry {
            case .item(let item): ItemContextMenu(item: item, play: resume)
            case .video(let video): VideoContextMenu(video: video, play: resume)
            }
        }
    }

    private func resume() {
        browser.play(home, playlists: playlists, collections: collections) {
            switch entry {
            case .item(let item): browser.play(item, in: model.catalog)
            case .video(let video): browser.play(video)
            }
        }
    }

    private func art(_ catalog: Catalog) -> ArtImage {
        switch entry {
        case .item(let item): ArtImage(item: catalog.show(of: item) ?? item, kind: .backdrop)
        case .video(let video): ArtImage(id: video.id, placeholder: .video)
        }
    }
}

struct InProgressRow: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    @Environment(CollectionsModel.self) private var collections: CollectionsModel?
    let item: Item
    var home: HomeEntry?

    var body: some View {
        let catalog = model.catalog
        Button(action: play) {
            HStack(spacing: 10) {
                ArtBlock(item: item, aspect: 16 / 9).frame(width: 88)
                    .overlay(alignment: .topTrailing) { WatchDot(status: catalog.watchStatus(item.id)) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Catalog.title(catalog.show(of: item) ?? item)).font(.system(size: 12, weight: .semibold))
                    Text(EpisodeText.line(item, catalog)).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    if let progress = catalog.progress(item.id) { ProgressBar(value: progress).padding(.top, 4) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { ItemContextMenu(item: item, play: play) }
    }

    private func play() {
        browser.play(home, playlists: playlists, collections: collections) { browser.play(item, in: model.catalog) }
    }
}

/// Next up: each tile plays at once, a playlist's or collection's inside it under its `4 of 27 in …` line.
struct NextUpStrip: View {
    let entries: [HomeEntry]

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(HomeRowSetting.KindPayload.nextUp.label).font(.system(size: 15, weight: .bold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(entries, id: \.self) { entry in
                            if let item = entry.item {
                                Tile(item: item, wide: true, plays: true, home: entry).frame(width: 224)
                            } else if let video = entry.video {
                                VideoTile(video: video, home: entry).frame(width: 224)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct Strip: View {
    let title: String
    let items: [Item]
    let wide: Bool
    /// The name of what the row shows part of, and the way to its whole list.
    var seeAll: (name: String, open: () -> Void)?
    /// A tile plays its title instead of opening it.
    var plays = false

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).font(.system(size: 15, weight: .bold))
                    Spacer()
                    if let seeAll {
                        Button("See all", action: seeAll.open).buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.amber)
                            .accessibilityLabel("See all \(seeAll.name)")
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(items) { Tile(item: $0, wide: wide, plays: plays).frame(width: wide ? 224 : 120) }
                    }
                }
            }
        }
    }
}

struct Tile: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    @Environment(CollectionsModel.self) private var collections: CollectionsModel?
    let item: Item
    var wide = false
    /// Plays at once, with a play arrow over the art; the context menu goes to the details.
    var plays = false
    /// Next up's entry: a playlist or collection it plays in, whose line takes the show's.
    var home: HomeEntry?

    var body: some View {
        let catalog = model.catalog
        // Offline, a title not on this device opens its details, which read from the replica.
        let plays = self.plays && !app.needsServer(.play, item.id)
        Button {
            if plays { play() } else { browser.open(item) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                let progress = catalog.resumeProgress(item.id)
                ArtBlock(
                    item: item, aspect: wide ? 16 / 9 : 2 / 3,
                    badges: StatusBadges(id: item.id, overBar: progress != nil)
                )
                .overlay(alignment: .topTrailing) { WatchDot(status: catalog.watchStatus(item.id)) }
                .overlay { if plays { PlayBadge() } }
                .overlay(alignment: .bottom) {
                    if let progress { ProgressBar(value: progress).padding(6) }
                }
                Text(Catalog.title(item)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(home?.containerLine ?? Format.subline(item, catalog))
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(item.id)
        .labeled(plays ? EpisodeText.playLabel(item, catalog) : nil)
        .contextMenu { ItemContextMenu(item: item, play: play, details: plays ? { browser.open(item) } : nil) }
    }

    private func play() {
        browser.play(home, playlists: playlists, collections: collections) { browser.play(item, in: model.catalog) }
    }
}
