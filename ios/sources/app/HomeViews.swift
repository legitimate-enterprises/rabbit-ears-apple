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
            .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
        }
        // Again when a player closes, so a video just watched leaves the strip.
        .reloadingHome(
            home, with: model,
            also: "\(browser.playing?.id.uuidString ?? "")/\(browser.revision - browser.watchedRises)"
        )
        .onChange(of: home.settled, initial: true) { _, ready in
            if ready { app.launching.handOff() }
        }
        .pulling {
            async let catalog: Void = model.load()
            if let server = app.endpoint { await home.load(model, server: server) }
            await catalog
        }
    }

    @ViewBuilder
    private func row(_ row: HomeRow) -> some View {
        switch row.kind {
        case .continueWatching:
            if let hero = HomeHero(row.resumables) {
                HeroTile(
                    entry: hero.hero, home: row.entries.first { ($0.item?.id ?? $0.video?.id) == hero.hero.itemId })
                ProgressStrip(entries: hero.alsoInProgress)
            }
        case .nextUp:
            Strip(
                title: HomeRowSetting.KindPayload.nextUp.label, items: row.items, width: 170, wide: true, plays: true,
                entries: row.entries)
        case .onNow: OnNowStrip(list: row.stations)
        case .occasion:
            if let occasion = row.occasion {
                Strip(
                    title: occasion.rowTitle, items: row.items, width: 110, wide: false,
                    seeAll: (occasion.name, { browser.open(.occasion(occasion)) }))
            }
        case .recentlyAdded:
            Strip(title: HomeRowSetting.KindPayload.recentlyAdded.label, items: row.items, width: 110, wide: false)
        case .newVideos: NewFromChannels(videos: row.videos)
        case .unknown: EmptyView()
        }
    }
}

/// Home's Also in progress under the hero: titles and videos, latest played first.
struct ProgressStrip: View {
    let entries: [Resumable]

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Also in progress").font(.system(size: 20, weight: .bold))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(entries) { entry in
                            switch entry {
                            case .item(let item): Tile(item: item, wide: true).rowTile(170, .wideRow)
                            case .video(let video): VideoTile(video: video).rowTile(170, .wideRow)
                            }
                        }
                    }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .padding(.horizontal, -20)
            }
        }
    }
}

/// Home's first slot: what was played last.
struct HeroTile: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(Services.self) private var services
    @Environment(\.shellLayout) private var layout
    let entry: Resumable
    /// Home's own entry, which names the playlist or collection Resume plays in.
    var home: HomeEntry?
    @Environment(AppModel.self) private var app
    /// A video's channel's mark, which its menu's For checks.
    @State private var channelMark: Audience?

    var body: some View {
        let catalog = model.catalog
        VStack(alignment: .leading, spacing: 4) {
            Spacer(minLength: 0)
            Text("Continue Watching").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Text(entry.title(catalog)).font(.system(size: 26, weight: .bold)).lineLimit(2)
            Text(entry.line(catalog)).font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(hex: Palette.heroLine))
            if let line = home?.containerLine {
                Text(line).font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.top, 4)
            }
            HStack(spacing: 10) {
                Button {
                    resume(catalog)
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .needsServer(.play, entry.itemId)
                Button("Details") { browser.open(Route(details: entry)) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 10)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
        .background {
            art(catalog)
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .bottom) {
                    if let progress = entry.progress(catalog) { ProgressBar(value: progress, height: 4) }
                }
        }
        .clipShape(.rect(cornerRadius: 14))
        .contentShape(.rect)
        .contextMenu {
            switch entry {
            case .item(let item): TitleMenu(item: item, tile: true, play: { resume(catalog) })
            case .video(let video):
                VideoMenu(video: video, tile: true, audience: channelMark, play: { resume(catalog) })
            }
        }
        .task(id: "\(entry.id)/\(browser.revision)") {
            if case .video(let video) = entry, app.activeProfile?.kind == .adult {
                channelMark = await services.youtube.channelMark(video.channelId)
            }
        }
        .onTapGesture {
            switch entry {
            case .item(let item): browser.open(catalog.show(of: item) ?? item)
            case .video(let video): browser.open(.video(video.id))
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// In the playlist or collection it was playing in, so finishing it moves the place there.
    private func resume(_ catalog: Catalog) {
        let stand =
            switch entry {
            case .item(let item): item
            case .video(let video): Item(video: video)
            }
        guard let home, home.containerLine != nil else { return browser.play(stand, in: catalog) }
        Task {
            if let queue = await home.queue(playlists: services.playlists, collections: services.collections) {
                browser.play(queue)
            } else {
                browser.play(stand, in: catalog)
            }
        }
    }

    private var height: CGFloat {
        switch layout {
        case .phone: 210
        case .tabs: 330
        case .sidebar: 236
        }
    }

    private func art(_ catalog: Catalog) -> ArtImage {
        switch entry {
        case .item(let item): ArtImage(item: catalog.show(of: item) ?? item, kind: .backdrop)
        case .video(let video): ArtImage(id: video.id, kind: .poster, placeholder: .video)
        }
    }
}

struct Strip: View {
    let title: String
    let items: [Item]
    let width: CGFloat
    let wide: Bool
    /// The name of what the row shows part of, and the way to its whole list.
    var seeAll: (name: String, open: () -> Void)?
    /// A tile plays its title instead of opening it.
    var plays = false
    /// Home's entries for the tiles, which name the playlist or collection a title plays in.
    var entries: [HomeEntry] = []

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).font(.system(size: 20, weight: .bold))
                    Spacer()
                    if let seeAll {
                        Button("See all", action: seeAll.open).buttonStyle(.plain)
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.amber)
                            .accessibilityLabel("See all \(seeAll.name)")
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { item in
                            Tile(
                                item: item, wide: wide, plays: plays,
                                home: entries.first { $0.item?.id == item.id && $0.containerLine != nil }
                            )
                            .rowTile(width, wide ? .wideRow : .homeRow)
                        }
                    }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .padding(.horizontal, -20)
            }
        }
    }
}

struct Tile: View {
    @Environment(AppModel.self) private var app
    @Environment(Services.self) private var services
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    let item: Item
    var wide = false
    /// Plays at once, with a play arrow over the art; the context menu goes to the details.
    var plays = false
    /// Next up's entry for a title it plays in a playlist or collection, whose place it names under the title.
    var home: HomeEntry?

    var body: some View {
        let catalog = model.catalog
        // Offline, a title not on this device opens its details, which read from the replica.
        let plays = self.plays && !app.needsServer(.play, item.id)
        // A show's status walks every episode under it; once per render.
        let status = catalog.watchStatus(item.id)
        Button {
            if plays { play(catalog) } else { browser.open(item) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                ArtBlock(item: item, aspect: wide ? 16 / 9 : 2 / 3)
                    .overlay(alignment: .topTrailing) { WatchDot(status: status) }
                    .overlay { if plays { PlayBadge() } }
                    .overlay(alignment: .bottomLeading) {
                        if let progress = catalog.resumeProgress(item.id) { ProgressBar(value: progress) }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(Catalog.title(item)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(home?.containerLine ?? Format.subline(item, catalog))
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(item.id)
        .labeled(plays ? EpisodeText.playLabel(item, catalog) : nil)
        .contextMenu {
            SelectMenuItem(id: item.id)
            if plays { Button("Go to details", systemImage: "info.circle") { browser.open(item) } }
            TitleMenu(item: item, tile: true, play: home.map { _ in { play(catalog) } })
        }
    }

    private func play(_ catalog: Catalog) {
        guard let home else { return browser.play(item, in: catalog) }
        Task {
            if let queue = await home.queue(playlists: services.playlists, collections: services.collections) {
                browser.play(queue)
            } else {
                browser.play(item, in: catalog)
            }
        }
    }
}

extension View {
    /// A tile's width in a row that scrolls sideways: fixed on a phone; on a wide iPad, as many
    /// across the row as the layout gives `grid`.
    func rowTile(_ width: CGFloat, _ grid: GridKind) -> some View { modifier(RowTile(width: width, grid: grid)) }
}

private struct RowTile: ViewModifier {
    @Environment(\.shellLayout) private var layout
    let width: CGFloat
    let grid: GridKind

    func body(content: Content) -> some View {
        if layout.wide {
            // The rows' stacks space their tiles 12pt apart.
            content.containerRelativeFrame(.horizontal, count: layout.columns(grid), spacing: 12)
        } else {
            content.frame(width: width)
        }
    }
}
