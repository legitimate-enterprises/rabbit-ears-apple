import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

enum SidebarSection: Hashable {
    case home, tv, movies, music, youtube, stations
    case playlist(UID)
    case station(UID)

    /// Every profile's libraries; the server filters what a kid sees in each.
    static let libraries: [SidebarSection] = [.home, .tv, .movies, .music, .youtube, .stations]
    /// Cmd-1 to Cmd-6, in this order.
    static let numbered: [SidebarSection] = [.home, .movies, .tv, .music, .youtube, .stations]

    /// The libraries a section lists; nil for a section that always shows.
    var library: LibrarySection? {
        switch self {
        case .tv: .tv
        case .movies: .movies
        case .music: .music
        case .youtube: .youtube
        default: nil
        }
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .tv: "TV"
        case .movies: "Movies"
        case .music: "Music"
        case .youtube: "YouTube"
        case .stations: "Stations"
        case .playlist: "Playlist"
        case .station: "Station"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .tv: "tv"
        case .movies: "film"
        case .music: "music.note"
        case .youtube: "play.rectangle"
        case .playlist: "music.note.list"
        case .station, .stations: "antenna.radiowaves.left.and.right"
        }
    }
}

/// The sidebar's Playlists, for an adult or once one is shared, and an adult's own Stations once
/// there is one.
struct ListsSidebarSections: View {
    let playlists: PlaylistsModel?
    let stations: StationsModel?
    let adult: Bool

    var body: some View {
        if let playlists, !playlists.playlists.isEmpty || adult {
            Section {
                ForEach(playlists.playlists, id: \.id) { playlist in
                    SidebarPlaylistRow(playlist: playlist)
                        .tag(SidebarSection.playlist(playlist.id))
                        .environment(playlists)
                }
            } header: {
                Text("Playlists")
            }
        }
        if let stations, adult, !stations.mine.isEmpty {
            Section {
                ForEach(stations.mine) { station in
                    HStack(spacing: 5) {
                        Text(station.name)
                        StatusBadges(id: nil, smart: station.smart == true, inline: true)
                    }
                    .tag(SidebarSection.station(station.id))
                }
            } header: {
                Text("Stations")
            }
        }
    }
}

/// A sidebar playlist, its right-click menu the playlist's More over the replica's place.
private struct SidebarPlaylistRow: View {
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let playlist: Playlist
    @State private var order: ContainerOrder?

    var body: some View {
        HStack(spacing: 5) {
            Text(playlist.name)
            StatusBadges(
                id: playlist.id, scope: .playlist, shared: playlist.isShared, smart: playlist.marksSmart, inline: true)
        }
        .contextMenu { PlaylistMore(playlist: playlist, order: order) }
        .task(id: "\(playlist.id)/\(browser.revision)") { await loadOrder() }
        .refreshingOnWatch(of: Set(order?.itemIds ?? []).union([playlist.id])) { await loadOrder() }
    }

    private func loadOrder() async {
        order = await playlists.order(of: playlist, catalog: catalog, kept: true)
    }
}
