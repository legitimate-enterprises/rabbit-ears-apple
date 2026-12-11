import RabbitEarsKit
import SwiftUI

/// Next, then Previous, each only when there is one, each opening in place of this page.
struct NeighborSections: View {
    let related: ItemRelated?

    var body: some View {
        ForEach(related?.neighbors ?? [], id: \.isNext) { neighbor in
            NeighborSection(heading: neighbor.heading) {
                EpisodeRow(item: neighbor.item, numbered: false, replaces: true)
            }
        }
    }
}

struct NeighborSection<Card: View>: View {
    let heading: String
    @ViewBuilder let card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(heading).font(.system(size: 17, weight: .bold)).padding(.bottom, 4)
            card
        }
    }
}

/// A movie's collections, each as one of the home screen's strips.
struct RelatedStrips: View {
    let related: ItemRelated

    var body: some View {
        ForEach(related.collections, id: \.collection.id) {
            Strip(title: $0.collection.name, items: $0.items, width: 110, wide: false)
        }
    }
}
