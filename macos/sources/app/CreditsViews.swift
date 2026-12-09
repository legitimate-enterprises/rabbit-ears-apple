import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A colored circle with the person's initial, or their headshot once it
/// arrives; name and role beneath. Selecting it opens their titles.
struct PersonCircle: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(\.displayScale) private var scale
    let id: Person.ID
    let name: String
    let detail: String?
    let headshot: String?
    var size: CGFloat = 72
    @State private var image: NSImage?

    var body: some View {
        Button {
            browser.open(person: id)
        } label: {
            VStack(spacing: 6) {
                Headshot(name: name, color: Theme.placeholder(id), image: image, size: size)
                Text(name).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(2) }
            }
            .multilineTextAlignment(.center)
            .frame(width: size + 24, alignment: .top)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(detail.map { "\(name), \($0)" } ?? name)
        .task(id: headshot) {
            guard let headshot else { return }
            image = await headshotImage(app, headshot, size: size, scale: scale)
        }
        .onDisappear { image = nil }
    }
}

@MainActor
private func headshotImage(_ app: AppModel, _ url: String, size: CGFloat, scale: CGFloat) async -> NSImage? {
    await app.artwork?.image(url: url, maxPixel: ArtImage.pixels(size, scale)).map {
        NSImage(cgImage: $0, size: .zero)
    }
}

/// Whether this Mac plays the file as is or the server converts it.
struct PlayabilityLine: View {
    let verdict: Components.Schemas.Verdict

    var body: some View {
        let direct = verdict == .directPlay
        Label(Format.playability(verdict), systemImage: direct ? "checkmark.circle.fill" : "bolt.fill")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(direct ? Theme.green : Theme.amber)
    }
}

/// Cast in billing order as circles, then crew in the server's order.
struct CreditsSection: View {
    let credits: Credits

    var body: some View {
        if !credits.cast.isEmpty {
            PeopleRow(title: "Cast") {
                ForEach(Array(credits.cast.enumerated()), id: \.offset) { _, credit in
                    PersonCircle(
                        id: credit.personId, name: credit.name, detail: credit.character, headshot: credit.headshotUrl)
                }
            }
        }
        CrewRow(crew: credits.crewPeople)
    }
}

/// Key crew as circles, each with their jobs beneath; absent when there is none.
struct CrewRow: View {
    let crew: [CrewMember]

    var body: some View {
        if !crew.isEmpty {
            PeopleRow(title: "Crew") {
                ForEach(Array(crew.enumerated()), id: \.offset) { _, member in
                    PersonCircle(
                        id: member.personId, name: member.name, detail: member.job, headshot: member.headshotUrl)
                }
            }
        }
    }
}

private struct PeopleRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .bold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) { content }
            }
        }
    }
}

/// A person and every movie and show crediting them that this profile may see.
struct PersonView: View {
    @Environment(CatalogModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    let id: Person.ID
    @State private var found: (Person, [Item])?
    @State private var loaded = false
    @State private var image: NSImage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let person = found?.0, let items = found?.1 {
                    HStack(spacing: 18) {
                        Headshot(name: person.name, color: Theme.placeholder(person.id), image: image, size: 120)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(person.name).font(.system(size: 26, weight: .bold))
                            Text(items.count == 1 ? "1 title" : "\(items.count) titles")
                                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 14, alignment: .top)], spacing: 16) {
                        ForEach(items) { Tile(item: model.catalog.item($0.id) ?? $0) }
                    }
                } else if loaded {
                    ContentUnavailableView("Not available", systemImage: "person.crop.circle.badge.questionmark")
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(EdgeInsets(top: 18, leading: 22, bottom: 24, trailing: 22))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .pageTitle(found?.0.name ?? "")
        .task(id: id) {
            found = await model.person(id)
            loaded = true
            if let url = found?.0.headshotUrl { image = await headshotImage(app, url, size: 120, scale: scale) }
        }
    }
}
