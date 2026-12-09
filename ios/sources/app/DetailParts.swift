import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct MetaLine: View {
    let parts: [String]
    var tags: [String] = []
    var left: String?

    /// One line when it fits the phone's width, else the tags and time left wrap below.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                texts
                extras
            }
            VStack(spacing: 6) {
                HStack(spacing: 10) { texts }
                HStack(spacing: 10) { extras }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Theme.secondary)
    }

    @ViewBuilder private var texts: some View {
        let line = Format.joined(parts)
        if !line.isEmpty { Text(line) }
    }

    @ViewBuilder
    private var extras: some View {
        ForEach(tags, id: \.self) { Tag(text: $0) }
        if let left { Text(left).foregroundStyle(Theme.amber) }
    }
}

/// A detail, stacked: the key small above its value.
struct KeyValue<Value: View>: View {
    let key: String
    @ViewBuilder var value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            value.font(.system(size: 15)).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

extension KeyValue where Value == Text {
    init(key: String, value: String) {
        self.init(key: key) { Text(value) }
    }
}

/// The centered poster, title and meta line every non-episode page opens with. On a wide iPad it is
/// two parts for `DetailColumns`: the poster and actions, then the title, meta line and synopsis.
struct DetailHeader<Actions: View, Below: View>: View {
    @Environment(\.shellLayout) private var layout
    let item: Item
    let title: String
    let posterWidth: CGFloat
    let meta: MetaLine
    var genres = false
    var progress: Double?
    @ViewBuilder var actions: Actions
    /// Whatever goes between the buttons and the synopsis, such as Watch together's state.
    @ViewBuilder var below: Below
    /// On a wide iPad, the title stands under the poster rather than beside it, as a season's does.
    var titledUnderArt = false

    var body: some View {
        if layout.wide {
            VStack(alignment: .leading, spacing: 12) {
                ArtBlock(item: item, radius: 10)
                    .overlay(alignment: .bottom) { if let progress { ProgressBar(value: progress, height: 4) } }
                if titledUnderArt { titles(size: 28) }
                VStack(spacing: 10) { actions }
            }
            VStack(alignment: .leading, spacing: 16) {
                if !titledUnderArt { titles(size: 34) }
                below
                if let overview = item.metadata?.overview {
                    Text(overview).font(.system(size: 15)).foregroundStyle(Theme.synopsis)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            }
        } else {
            stacked
        }
    }

    private func titles(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: size, weight: .bold)).accessibilityAddTraits(.isHeader)
            meta
            if genres { GenreTags(item: item) }
        }
    }

    private var stacked: some View {
        VStack(spacing: 14) {
            ArtBlock(item: item, radius: 10).frame(width: posterWidth)
                .overlay(alignment: .bottom) { if let progress { ProgressBar(value: progress, height: 4) } }
            VStack(spacing: 6) {
                Text(title).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                meta
                if genres { GenreTags(item: item) }
            }
            VStack(spacing: 10) { actions }
            below
            if let overview = item.metadata?.overview {
                Text(overview).font(.system(size: 14)).foregroundStyle(Theme.synopsis)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

extension DetailHeader where Below == EmptyView {
    init(
        item: Item, title: String, posterWidth: CGFloat, meta: MetaLine, genres: Bool = false,
        progress: Double? = nil, titledUnderArt: Bool = false, @ViewBuilder actions: () -> Actions
    ) {
        self.init(
            item: item, title: title, posterWidth: posterWidth, meta: meta, genres: genres, progress: progress,
            actions: actions, below: { EmptyView() }, titledUnderArt: titledUnderArt)
    }
}

/// A detail page's parts, stacked on a phone. On a wide iPad the first part is a column of art and
/// actions, and the rest stack beside it.
struct DetailColumns<Content: View>: View {
    @Environment(\.shellLayout) private var layout
    var side: CGFloat = 250
    @ViewBuilder var content: Content

    var body: some View {
        if layout.wide {
            Group(subviews: content) { parts in
                HStack(alignment: .top, spacing: 28) {
                    if let first = parts.first { first.frame(width: side) }
                    VStack(alignment: .leading, spacing: 22) { ForEach(parts.dropFirst()) { $0 } }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 22) { content }
        }
    }
}

/// A season's way to its show's other seasons, which replace it.
struct SeasonPicker: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    let season: Item

    var body: some View {
        let seasons = season.parentId.map { model.catalog.children(of: $0).filter { $0.kind == .season } } ?? []
        if seasons.count > 1 {
            HStack(spacing: 8) {
                ForEach(seasons) { other in
                    let current = other.id == season.id
                    Button(Catalog.title(other)) { if !current { browser.replace(with: other) } }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(current ? Theme.amber : Theme.primary)
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(Theme.raised, in: .capsule).overlay(Capsule().stroke(Theme.border))
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(current ? .isSelected : [])
                }
            }
        }
    }
}
