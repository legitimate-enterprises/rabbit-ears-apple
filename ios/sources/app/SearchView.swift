import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct SearchView: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @State private var search = ""
    @FocusState private var typing: Bool
    @State private var results: SearchResult?
    @State private var target: PlaylistTarget?
    @Environment(\.shellLayout) private var layout

    private var wide: Bool { layout.wide }
    /// On a wide iPad, the art in the wider column on the left and the lists on the right.
    private static let artSections: Set<SearchSection> = [.movies, .tv, .albums, .videos]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let results, !query.isEmpty {
                    if results.sections.isEmpty { EmptyNote(text: "Nothing matches “\(query)”.") }
                    if wide {
                        HStack(alignment: .top, spacing: 32) {
                            column(results.sections.filter(Self.artSections.contains), results)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            column(results.sections.filter { !Self.artSections.contains($0) }, results)
                                .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                                    (width - 72) * 2 / 5
                                }
                        }
                    } else {
                        column(results.sections, results)
                    }
                } else if !query.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
        }
        .background(Theme.ground)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $search, placement: wide ? .toolbar : .navigationBarDrawer(displayMode: .always), prompt: "Search"
        )
        .searchFocused($typing)
        // Back from one of its results, a search keeps the keyboard down.
        .onAppear { if search.isEmpty { typing = true } }
        .addToPlaylist($target)
        .toolbar { BrowseToolbar(search: false) }
        .task(id: query) {
            guard !query.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = await model.search(query)
            if !Task.isCancelled { results = found ?? .empty }
        }
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    private func column(_ sections: [SearchSection], _ results: SearchResult) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(sections, id: \.self) { section in
                VStack(alignment: .leading, spacing: 10) {
                    Text(section.rawValue).font(.system(size: 17, weight: .bold))
                    content(section, results)
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ section: SearchSection, _ results: SearchResult) -> some View {
        switch section {
        case .movies: titles(results.movies)
        case .tv: titles(results.tv)
        case .people:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(results.people) { person in
                        PersonCircle(
                            id: person.id, name: person.name, detail: nil, headshot: person.headshotUrl)
                    }
                }
            }
        case .artists:
            ForEach(results.artists, id: \.id) { artist in
                Button(artist.name) { browser.open(.artist(artist.id)) }
                    .buttonStyle(.plain).font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            }
        case .albums:
            ColumnGrid(.albums, count: wide ? 4 : nil) {
                ForEach(results.albums, id: \.id) { AlbumTile(album: $0) }
            }
        case .songs:
            ForEach(Array(results.songs.enumerated()), id: \.element.id) { index, song in
                SongRow(song: song, art: true, target: $target) {
                    Task { await services.player.play(results.songs, from: index, source: "Search") }
                }
            }
        case .channels: ChannelsGrid(channels: results.channels)
        case .videos:
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: wide ? 200 : 150), spacing: 12, alignment: .top)], spacing: 14
            ) {
                ForEach(results.videos, id: \.id) { VideoTile(video: $0) }
            }
        }
    }

    private func titles(_ items: [Item]) -> some View {
        ColumnGrid(.posters, count: wide ? 4 : nil) {
            ForEach(items) { Tile(item: model.catalog.item($0.id) ?? $0) }
        }
    }
}

/// A magnifying glass on a phone; on a wide iPad, what looks like the search field it opens.
struct SearchButton: View {
    @Environment(Browser.self) private var browser
    @Environment(\.shellLayout) private var layout

    var body: some View {
        Button {
            browser.search()
        } label: {
            if layout.wide {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text("Search")
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.secondary).frame(width: 260)
            } else {
                Image(systemName: "magnifyingglass")
            }
        }.accessibilityLabel("Search")
    }
}
