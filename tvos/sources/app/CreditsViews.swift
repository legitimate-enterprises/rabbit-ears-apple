import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A titled row of people circles; each opens the person's titles.
private struct PeopleRow<People: View>: View {
    let title: String
    @ViewBuilder var people: People

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(title).font(.system(size: 34, weight: .bold))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 40) { people }.padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

/// Cast in billing order.
struct CastRow: View {
    let credits: Credits

    var body: some View {
        PeopleRow(title: "Cast") {
            ForEach(Array(credits.cast.enumerated()), id: \.offset) { _, credit in
                PersonCircle(
                    id: credit.personId, name: credit.name, detail: credit.character, headshot: credit.headshotUrl)
            }
        }
    }
}

/// Crew in the server's order, each with their jobs.
struct CrewRow: View {
    let credits: Credits

    var body: some View {
        PeopleRow(title: "Crew") {
            ForEach(credits.crewPeople, id: \.personId) { member in
                PersonCircle(id: member.personId, name: member.name, detail: member.job, headshot: member.headshotUrl)
            }
        }
    }
}

/// A colored circle with the person's initial, or their headshot once it arrives; name and role beneath.
struct PersonCircle: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let id: Person.ID
    let name: String
    let detail: String?
    let headshot: String?
    @State private var image: UIImage?

    var body: some View {
        Button {
            browser.open(person: id)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Headshot(name: name, color: Theme.placeholder(id), image: image, size: 104)
                Text(name).font(.system(size: 26, weight: .semibold)).lineLimit(1).padding(.top, 14)
                if let detail { Text(detail).font(.system(size: 24)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(width: 212, alignment: .leading)
        }
        .buttonStyle(CardButtonStyle(scale: 1.06))
        .accessibilityLabel(detail.map { "\(name), \($0)" } ?? name)
        .task(id: headshot) {
            guard let headshot else { return }
            image = await app.artwork?.image(url: headshot, maxPixel: 256).map(UIImage.init(cgImage:))
        }
        .onDisappear { image = nil }
    }
}
