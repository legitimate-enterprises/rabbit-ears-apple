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
        // Rows to show, or the answer that there are none, is what the launch's splash waits on.
        .onChange(of: home.loaded || !home.rows.isEmpty, initial: true) { _, ready in
            if ready { app.launching.handOff() }
        }
    }

    @ViewBuilder
    private func row(_ row: HomeRow) -> some View {
        switch row.kind {
        case .continueWatching:
            if let hero = HomeHero(row.resumables) {
                if hero.alsoInProgress.isEmpty {
                    HeroTile(entry: hero.hero, wide: true)
                } else {
                    // Beside the hero while a row there has room for its title, otherwise under it.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 18) {
                            HeroTile(entry: hero.hero, wide: false)
                            AlsoInProgress(entries: hero.alsoInProgress).frame(minWidth: 240, maxWidth: 320)
                        }
                        VStack(alignment: .leading, spacing: 18) {
                            HeroTile(entry: hero.hero, wide: true)
                            AlsoInProgress(entries: hero.alsoInProgress)
                        }
                    }
                }
            }
        case .nextUp: Strip(title: "Next up", items: row.items, wide: true, plays: true)
        case .onNow: OnNowStrip(list: row.stations)
        case .occasion:
            if let occasion = row.occasion {
                Strip(
                    title: occasion.rowTitle, items: row.items, wide: false,
                    seeAll: (occasion.name, { browser.open(.occasion(occasion)) }))
            }
        case .recentlyAdded: Strip(title: "Recently added", items: row.items, wide: false)
        case .newVideos: VideoStrip(title: "New from your channels", videos: row.videos)
        }
    }
}

private struct AlsoInProgress: View {
    let entries: [Resumable]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Also in progress").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondary)
            ForEach(entries.prefix(3)) { entry in
                switch entry {
                case .item(let item): InProgressRow(item: item)
                case .video(let video): InProgressVideoRow(video: video)
                }
            }
        }
    }
}

struct HeroTile: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    let entry: Resumable
    let wide: Bool

    var body: some View {
        let catalog = model.catalog
        VStack(alignment: .leading, spacing: 6) {
            Spacer()
            Text("Continue watching").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Text(entry.title(catalog)).font(.system(size: 26, weight: .bold))
            Text(entry.line(catalog)).font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(hex: 0xD5D8E6))
            if let progress = entry.progress(catalog) {
                ProgressBar(value: progress).frame(width: 240).padding(.top, 4)
            }
            HStack(spacing: 10) {
                Button {
                    switch entry {
                    case .item(let item): browser.play(item, in: catalog)
                    case .video(let video): browser.play(video)
                    }
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle(height: 30))
                .needsServer(.play, entry.itemId)
                Button("Details") {
                    switch entry {
                    case .item(let item): browser.open(catalog.show(of: item) ?? item)
                    case .video(let video): browser.open(.video(video.id))
                    }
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
                .clipShape(.rect(cornerRadius: 10))
        }
        .contextMenu {
            switch entry {
            case .item(let item):
                ItemContextMenu(
                    item: item, play: { browser.play(item, in: catalog) },
                    goToShow: (item.kind == .episode ? catalog.show(of: item) : nil).map { show in
                        { browser.open(show) }
                    })
            case .video(let video): VideoContextMenu(video: video)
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
    let item: Item

    var body: some View {
        let catalog = model.catalog
        Button {
            browser.play(item, in: catalog)
        } label: {
            HStack(spacing: 10) {
                ArtBlock(item: item, aspect: 16 / 9).frame(width: 88)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Catalog.title(catalog.show(of: item) ?? item)).font(.system(size: 12, weight: .semibold))
                    Text(EpisodeText.line(item, catalog)).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    if let progress = catalog.progress(item.id) { ProgressBar(value: progress).padding(.top, 4) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            ItemContextMenu(
                item: item, play: { browser.play(item, in: catalog) },
                goToShow: (item.kind == .episode ? catalog.show(of: item) : nil).map { show in
                    { browser.open(show) }
                })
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
    let item: Item
    var wide = false
    /// Plays at once, with a play arrow over the art; the context menu goes to the details.
    var plays = false

    var body: some View {
        let catalog = model.catalog
        let show = item.kind == .episode ? catalog.show(of: item) : nil
        // Offline, a title not on this device opens its details, which read from the replica.
        let plays = self.plays && !app.needsServer(.play, item.id)
        Button {
            if plays { browser.play(item, in: catalog) } else { browser.open(item) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                let progress = catalog.resumeProgress(item.id)
                ArtBlock(
                    item: item, aspect: wide ? 16 / 9 : 2 / 3,
                    badges: StatusBadges(id: item.id, overBar: progress != nil)
                )
                .overlay(alignment: .topTrailing) { marker(catalog) }
                .overlay { if plays { PlayBadge() } }
                .overlay(alignment: .bottom) {
                    if let progress { ProgressBar(value: progress).padding(6) }
                }
                Text(Catalog.title(show ?? item)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(item.kind == .episode ? EpisodeText.line(item, catalog) : catalog.caption(item))
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(item.id)
        .labeled(plays ? EpisodeText.playLabel(item, catalog) : nil)
        .contextMenu {
            ItemContextMenu(
                item: item, play: { browser.play(item, in: catalog) },
                goToShow: show.map { show in { browser.open(show) } },
                details: plays ? { browser.open(item) } : nil)
        }
    }

    @ViewBuilder
    private func marker(_ catalog: Catalog) -> some View {
        let unwatched = catalog.unwatchedCount(item.id)
        if item.kind == .show, unwatched > 0 {
            Text("\(unwatched) new").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.ground)
                .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.amber, in: .capsule).padding(6)
        } else if item.kind == .movie, unwatched > 0 {
            Circle().fill(Theme.amber).frame(width: 10, height: 10)
                .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 2)).padding(8)
                .accessibilityLabel("Unwatched")
        }
    }
}
