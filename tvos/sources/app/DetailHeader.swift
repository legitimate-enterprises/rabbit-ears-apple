import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

extension View {
    /// Full width, so Up from anywhere in the rows below a page's header reaches the controls beside the poster.
    func headerFocusSection() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).focusSection().focusedValue(\.inDetailHeader, true)
    }

    /// On a page's scroll view: focus moving into its header scrolls back to the top, so the art and title show
    /// whole rather than only as far as the focused control.
    func revealsHeaderOnFocus() -> some View { modifier(HeaderReveal()) }
}

extension FocusedValues {
    @Entry var inDetailHeader: Bool?
}

private struct HeaderReveal: ViewModifier {
    @FocusedValue(\.inDetailHeader) private var inHeader
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onChange(of: inHeader) { if inHeader == true { withAnimation { position.scrollTo(edge: .top) } } }
    }
}

/// The header every detail page shares: eyebrow links, title with its rating, facts, and the format line.
struct DetailHeader: View {
    @Environment(Browser.self) private var browser
    let eyebrow: [DetailHeading.Link]
    let title: String
    let rating: String?
    let facts: String
    var titleSize: CGFloat = 80
    /// Each line centered, as in a season's column, rather than from the leading edge.
    var centered = false
    /// Appended to the facts line, such as the time left.
    var left: String?
    var format: [FormatPart] = []
    /// A last part of the facts line that opens something, such as a video's channel.
    var link: (text: String, route: Route)?

    init(
        heading: DetailHeading, titleSize: CGFloat = 80, centered: Bool = false, left: String? = nil,
        format: [FormatPart] = []
    ) {
        (eyebrow, title, rating, facts) = (heading.eyebrow, heading.title, heading.rating, heading.facts)
        (self.titleSize, self.centered, self.left, self.format) = (titleSize, centered, left, format)
    }

    /// A page with no catalog item behind it, such as a YouTube video.
    init(title: String, facts: String, format: [FormatPart], link: (text: String, route: Route)) {
        (eyebrow, self.title, rating, self.facts) = ([], title, nil, facts)
        (titleSize, left, self.format, self.link) = (80, nil, format, link)
    }

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 0) {
            if !eyebrow.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(eyebrow.enumerated()), id: \.offset) { index, part in
                        if index > 0 { Text("·") }
                        Button(part.text) { browser.open(.item(part.itemId)) }.buttonStyle(CardButtonStyle(scale: 1.04))
                    }
                }
                .font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(title).font(.system(size: titleSize, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                if let rating = rating { RatingBadge(rating).foregroundStyle(Theme.secondary) }
            }
            HStack(spacing: 8) {
                let line = Format.joined([facts, left])
                if !line.isEmpty { Text(link == nil ? line : line + " ·") }
                if let link { Button(link.text) { browser.open(link.route) }.buttonStyle(CardButtonStyle(scale: 1.04)) }
            }
            .font(.system(size: 30)).foregroundStyle(Theme.secondary).padding(.top, 12)
            if !format.isEmpty {
                FormatLineView(format).font(.system(size: 28)).foregroundStyle(Theme.secondary).padding(.top, 8)
            }
        }
        .multilineTextAlignment(centered ? .center : .leading)
    }
}
