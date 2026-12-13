import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct SeasonTile: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    let item: Item
    /// The pages it is on, whose Go to its menu leaves out.
    var here: Set<MenuGoTo> = []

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
        .titleMenu(TitleMenu(model: model, app: app, browser: browser, item: item), here: here)
    }
}

struct EpisodeRow: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    let item: Item
    /// The pages it is on, whose Go to its menu leaves out.
    var here: Set<MenuGoTo> = []
    /// A season's own list numbers its episodes; a neighbor on a detail page does not.
    var numbered = true
    /// Opens in place of this page, so Back returns to where it was opened from.
    var replaces = false

    var body: some View {
        let catalog = model.catalog
        Button {
            if replaces { browser.replace(with: item) } else { browser.open(item) }
        } label: {
            HStack(alignment: .center, spacing: 28) {
                ArtBlock(item: item, aspect: 16 / 9, radius: 12).frame(width: 240)
                    .overlay(alignment: .bottom) {
                        if let progress = catalog.progress(item.id) { ProgressBar(value: progress, height: 6) }
                    }
                    .overlay(alignment: .topTrailing) { WatchDot(status: catalog.watchStatus(item.id)) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(numbered ? "\(item.episodeNumber ?? 0). \(Catalog.title(item))" : Catalog.title(item))
                        .font(.system(size: 32, weight: .bold))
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
        .titleMenu(TitleMenu(model: model, app: app, browser: browser, item: item), here: here)
    }
}

/// `Feb 7, 2025` from an episode's air date.
