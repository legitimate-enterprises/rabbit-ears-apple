import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The eyebrow, title with its rating, facts and format line of a movie, show, season or episode page.
struct HeadingBlock: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    let heading: DetailHeading
    var format: [FormatPart] = []
    /// The in-progress marker, last in the facts line.
    var left: String?
    var size: CGFloat = 26
    var centered = false

    var body: some View {
        let facts = Format.joined([heading.facts, left])
        VStack(alignment: centered ? .center : .leading, spacing: 6) {
            if !heading.eyebrow.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(heading.eyebrow.enumerated()), id: \.offset) { index, link in
                        if index > 0 { Text("·") }
                        Button(link.text) { if let target = model.catalog.item(link.itemId) { browser.open(target) } }
                            .buttonStyle(.plain)
                    }
                }
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(heading.title).font(.system(size: size, weight: .bold))
                    .multilineTextAlignment(centered ? .center : .leading).accessibilityAddTraits(.isHeader)
                if let rating = heading.rating { RatingBadge(rating).foregroundStyle(Theme.secondary) }
            }
            Group {
                if !facts.isEmpty { Text(facts) }
                if !format.isEmpty { FormatLineView(format) }
            }
            .font(.system(size: 13)).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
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

/// The centered poster and heading every non-episode page opens with. On a wide iPad it is
/// two parts for `DetailColumns`: the poster, then the heading, actions and synopsis, so the
/// actions have the width for one row.
struct DetailHeader<Actions: View, Below: View>: View {
    @Environment(\.shellLayout) private var layout
    let item: Item
    let heading: DetailHeading
    var format: [FormatPart] = []
    var left: String?
    let posterWidth: CGFloat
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
            }
            VStack(alignment: .leading, spacing: 16) {
                if !titledUnderArt { titles(size: 34) }
                VStack(spacing: 10) { actions }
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
        HeadingBlock(heading: heading, format: format, left: left, size: size)
    }

    private var stacked: some View {
        VStack(spacing: 14) {
            ArtBlock(item: item, radius: 10).frame(width: posterWidth)
                .overlay(alignment: .bottom) { if let progress { ProgressBar(value: progress, height: 4) } }
            HeadingBlock(heading: heading, format: format, left: left, centered: true)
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
        item: Item, heading: DetailHeading, format: [FormatPart] = [], left: String? = nil, posterWidth: CGFloat,
        progress: Double? = nil, titledUnderArt: Bool = false, @ViewBuilder actions: () -> Actions
    ) {
        self.init(
            item: item, heading: heading, format: format, left: left, posterWidth: posterWidth, progress: progress,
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
