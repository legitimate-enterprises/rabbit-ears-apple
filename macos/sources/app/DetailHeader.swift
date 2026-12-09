import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The header every detail page shares: eyebrow, title with rating, facts, and the format line.
struct DetailHeader: View {
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var model
    var eyebrow: [DetailHeading.Link] = []
    let title: String
    var rating: String?
    let facts: String
    /// Said last in the facts line, as part of it.
    var left: String?
    var format: [FormatPart] = []
    var channel: (name: String, id: UID)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !eyebrow.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(eyebrow.enumerated()), id: \.offset) { index, link in
                        if index > 0 { Text(Format.separator) }
                        Button(link.text) { if let item = model.catalog.item(link.itemId) { browser.open(item) } }
                            .buttonStyle(.plain)
                    }
                }
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 26, weight: .bold))
                if let rating = rating { RatingBadge(rating).foregroundStyle(Theme.secondary) }
            }
            HStack(spacing: 0) {
                Text(Format.joined([facts, left]))
                if let channel {
                    if !facts.isEmpty || left != nil { Text(Format.separator) }
                    Button(channel.name) { browser.open(.channel(channel.id)) }.buttonStyle(.plain).foregroundStyle(
                        Theme.amber)
                }
            }
            .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            if !format.isEmpty {
                FormatLineView(format).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
        }
    }
}
