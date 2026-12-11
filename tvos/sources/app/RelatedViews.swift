import RabbitEarsKit
import SwiftUI

/// Next, then Previous, side by side, each only when there is one, each opening in place of this page.
struct NeighborSections: View {
    let related: ItemRelated?

    var body: some View {
        NeighborShelf {
            ForEach(related?.neighbors ?? [], id: \.isNext) { neighbor in
                NeighborSection(heading: neighbor.heading) {
                    EpisodeRow(item: neighbor.item, numbered: false, replaces: true)
                }
            }
        }
    }
}

/// The page-wide row the neighbor sections share, so focus moves into it from anywhere above.
struct NeighborShelf<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 28) { content }.focusSection()
    }
}

struct NeighborSection<Card: View>: View {
    let heading: String
    @ViewBuilder let card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(heading).font(.system(size: 34, weight: .bold))
            card.background(Theme.card, in: .rect(cornerRadius: 20))
        }
    }
}

/// A movie's collections, each as one of the home screen's shelves.
struct RelatedShelves: View {
    let related: ItemRelated

    var body: some View {
        ForEach(related.collections, id: \.collection.id) {
            // The shelf brings the home screen's inset, which the page's padding already gives.
            Shelf(title: $0.collection.name, items: $0.items, wide: false).padding(.horizontal, -Theme.safeArea.leading)
        }
    }
}
