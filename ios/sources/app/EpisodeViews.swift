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
            VStack(alignment: .leading, spacing: 6) {
                ArtBlock(item: item).frame(width: 110)
                    .overlay(alignment: .topTrailing) { WatchDot(status: status) }
                    .overlay(alignment: .bottom) {
                        if let progress = model.catalog.resumeProgress(item.id) { ProgressBar(value: progress) }
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(Catalog.title(item)).font(.system(size: 12, weight: .semibold))
                    Text(Format.season(item, model.catalog)).font(.system(size: 11))
                        .foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(item.id)
        // Only on its show's page.
        .contextMenu { TitleMenu(item: item, tile: true, here: [.show]) }
    }
}

/// Its art plays the episode at once; the rest of the row opens its details.
struct EpisodeRow: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(\.shellLayout) private var layout
    let item: Item
    var current = false
    /// A season's own list numbers its episodes; a neighbor on a detail page does not.
    var numbered = true
    /// Opens in place of this page, so Back returns to where it was opened from.
    var replaces = false
    /// The pages its long-press menu is on, whose Go to it leaves out.
    var here: Set<MenuGoTo> = []

    /// The art's size and place, which the play button laid over it matches.
    private var artWidth: CGFloat { layout.wide ? 220 : 120 }
    private static let artAspect: CGFloat = 16 / 9
    private static let inset: CGFloat = 12

    var body: some View {
        let catalog = model.catalog
        // Offline, an episode not on this device has no play button; the whole row opens its details.
        let plays = !app.needsServer(.play, item.id)
        Button {
            if replaces { browser.replace(with: item) } else { browser.open(item) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ArtBlock(item: item, aspect: Self.artAspect, radius: 6).frame(width: artWidth)
                    .overlay(alignment: .bottomLeading) {
                        if let progress = catalog.progress(item.id) { ProgressBar(value: progress) }
                    }
                    .overlay(alignment: .topTrailing) { WatchDot(status: catalog.watchStatus(item.id)) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(numbered ? "\(item.episodeNumber ?? 0). \(Catalog.title(item))" : Catalog.title(item))
                        .font(.system(size: layout.wide ? 16 : 14, weight: .semibold))
                        .foregroundStyle(current ? Theme.amber : Theme.primary)
                    Text(
                        Format.episode(
                            item, catalog, inContext: true,
                            left: catalog.remainingMs(item.id).map { Format.remaining(ms: $0) })
                    )
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                    if let overview = item.metadata?.overview {
                        Text(overview).font(.system(size: layout.wide ? 14 : 12)).foregroundStyle(Theme.synopsis)
                            .lineLimit(layout.wide ? 3 : 2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, Self.inset)
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
        .overlay(alignment: .topLeading) {
            if plays {
                Button {
                    browser.play(item, in: catalog)
                } label: {
                    Color.clear.aspectRatio(Self.artAspect, contentMode: .fit).frame(width: artWidth)
                        .overlay { PlayBadge() }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(EpisodeText.playLabel(item, catalog))
                .padding(.top, Self.inset)
            }
        }
        .dimmedOffline(item.id)
        .contextMenu { TitleMenu(item: item, tile: true, here: here) }
    }
}
