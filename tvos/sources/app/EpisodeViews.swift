import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct SeasonTile: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    let item: Item

    var body: some View {
        let status = model.catalog.watchStatus(item.id)
        Button {
            browser.open(item)
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtBlock(item: item, aspect: 144 / 180).frame(width: 144)
                    .overlay(alignment: .topTrailing) { WatchDot(status: status) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Catalog.title(item)).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                    Text(Format.season(item, model.catalog)).font(.system(size: 26))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: 144, alignment: .leading)
            }
        }
        .buttonStyle(CardButtonStyle())
        .contextMenu { ItemContextMenu(item: item) }
    }
}

struct EpisodeRow: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    let item: Item

    var body: some View {
        let catalog = model.catalog
        Button {
            browser.open(item)
        } label: {
            HStack(alignment: .center, spacing: 28) {
                ArtBlock(item: item, aspect: 16 / 9, radius: 12).frame(width: 240)
                    .overlay(alignment: .bottom) {
                        if let progress = catalog.progress(item.id) { ProgressBar(value: progress, height: 6) }
                    }
                    .overlay(alignment: .topTrailing) { WatchDot(status: catalog.watchStatus(item.id)) }
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(item.episodeNumber ?? 0). \(Catalog.title(item))").font(.system(size: 32, weight: .bold))
                        .lineLimit(1)
                    Text(
                        Format.episode(
                            item, catalog, inContext: true,
                            left: catalog.remainingMs(item.id).map { Format.remaining(ms: $0) })
                    )
                    .font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1)
                    if let overview = item.metadata?.overview {
                        Text(overview).font(.system(size: 26)).lineLimit(1).opacity(0.9)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle())
        .contextMenu { ItemContextMenu(item: item) }
    }
}

struct UpNext: View {
    @Environment(CatalogModel.self) private var model
    let after: Item

    var body: some View {
        let catalog = model.catalog
        let episodes = catalog.show(of: after).map { catalog.episodes(under: $0.id) } ?? []
        let next = episodes.firstIndex { $0.id == after.id }.map { Array(episodes.dropFirst($0 + 1).prefix(2)) } ?? []
        if !next.isEmpty {
            VStack(alignment: .leading, spacing: 24) {
                Text("Up next").font(.system(size: 34, weight: .bold))
                HStack(alignment: .top, spacing: 28) {
                    ForEach(next) { EpisodeRow(item: $0).background(Theme.card, in: .rect(cornerRadius: 20)) }
                }
            }
            .focusSection()
        }
    }
}

/// `Feb 7, 2025` from an episode's air date.
