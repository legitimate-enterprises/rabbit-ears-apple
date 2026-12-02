import Foundation
import Observation
import RabbitEarsAPI

/// What the Music screen lists for the tab, sort and genre in view. A new
/// choice replaces the pager, so a slow answer to an old one never shows.
@MainActor
@Observable
public final class MusicBoard {
    public private(set) var albums: Pager<MusicAlbum>?
    public private(set) var artists: Pager<MusicArtist>?
    public private(set) var songs: Pager<MusicSong>?
    public private(set) var genres: [Genre] = []
    /// Each tab's rows before any filter, for the count's "of 412".
    public private(set) var totals: [MusicTab: Int] = [:]
    private let music: MusicModel

    public init(music: MusicModel) { self.music = music }

    public func loadGenres() async { genres = (try? await music.musicGenres()) ?? [] }

    /// Albums and Artists read on to the end so their count is whole; Songs
    /// can run to thousands and read on as the list scrolls (`loadMore`).
    /// Playlists belong to PlaylistsModel, and Stations to StationsModel. `reversed` runs the tab's sort backwards.
    public func load(
        _ tab: MusicTab, sort: MusicAlbumSort, songSort: MusicSongSort = .title, reversed: Bool = false,
        genre: Genre.ID?,
        favorites: Bool = false, onDevice: Set<UID>? = nil
    ) async {
        let music = music
        if tab != .playlists, tab != .stations, let total = try? await music.total(tab) { totals[tab] = total }
        switch tab {
        case .albums:
            let pager = Pager(counted: { offset in
                try await music.albums(
                    sort: sort, reversed: reversed, genreId: genre, favorites: favorites, onDevice: onDevice,
                    offset: offset, limit: 200)
            })
            await pager.loadMore()
            albums = pager
            await pager.loadAll()
        case .artists:
            let pager = Pager(counted: { offset in
                try await music.artists(
                    genreId: genre, favorites: favorites, onDevice: onDevice, offset: offset, limit: 200)
            })
            await pager.loadMore()
            artists = pager
            await pager.loadAll()
        case .songs:
            let pager = Pager(counted: { offset in
                try await music.songs(
                    sort: songSort, reversed: reversed, genreId: genre, favorites: favorites, onDevice: onDevice,
                    offset: offset, limit: 200)
            })
            await pager.loadMore()
            songs = pager
        case .playlists, .stations: break
        }
    }

    /// Re-reads the tab's rows without resetting them, so the scroll
    /// position and focus stay.
    public func refresh(_ tab: MusicTab) async {
        switch tab {
        case .albums: await albums?.refresh()
        case .artists: await artists?.refresh()
        case .songs: await songs?.refresh()
        case .playlists, .stations: break
        }
    }

    /// The count above the list: `1,210 albums`, the listing's own total from
    /// the first page, or `38 of 1,210 albums` while `filtered`; Stations is blank until they are read.
    public func caption(_ tab: MusicTab, playlists: Int, stations: Int? = nil, filtered: Bool = false) -> String {
        switch tab {
        case .albums: count(albums, tab, filtered)
        case .artists: count(artists, tab, filtered)
        case .songs: count(songs, tab, filtered)
        case .playlists: Self.plural(playlists, "playlist")
        case .stations: stations.map { Self.plural($0, "station") } ?? ""
        }
    }

    private func count(_ pager: Pager<some Sendable>?, _ tab: MusicTab, _ filtered: Bool) -> String {
        guard let pager, let list = tab.list else { return "" }
        guard filtered, let total = totals[tab] else { return Self.count(pager, list.noun) }
        return list.count(pager.count, of: total, filtered: true)
    }

    private static func count(_ pager: Pager<some Sendable>?, _ noun: String) -> String {
        guard let pager else { return "" }
        return plural(pager.count, noun) + (pager.countIsExact ? "" : "+")
    }

    private static func plural(_ count: Int, _ noun: String) -> String {
        count == 1 ? "1 \(noun)" : "\(count.formatted()) \(noun)s"
    }
}

extension MusicTab {
    /// The list whose controls the tab shows; Playlists and Stations have none.
    public var list: LibraryList? {
        switch self {
        case .albums: .albums
        case .artists: .artists
        case .songs: .songs
        case .playlists, .stations: nil
        }
    }

    /// `playlists` is what `PlaylistsModel.offersView` decides.
    public static func tabs(playlists: Bool) -> [MusicTab] {
        playlists ? allCases : allCases.filter { $0 != .playlists }
    }
}
