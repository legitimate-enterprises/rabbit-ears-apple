import Foundation
import GRDB
import RabbitEarsAPI

public typealias MusicArtist = Components.Schemas.MusicArtist
public typealias MusicAlbum = Components.Schemas.MusicAlbum
public typealias MusicSong = Components.Schemas.MusicSong
public typealias MusicRecent = Components.Schemas.MusicRecent
public typealias MusicAlbumSort = Components.Schemas.MusicAlbumSort
public typealias MusicSongSort = Components.Schemas.MusicSongSort

/// What a letter index counts.
public enum MusicLetterGroup: Sendable {
    case albums, artists
}

/// How many albums or artists file under one letter.
public struct MusicLetterCount: Hashable, Sendable {
    public let letter: String
    public let count: Int
}

/// Artists, albums and songs matching a search, best first.
public struct MusicSearchResult: Hashable, Sendable {
    public let artists: [MusicArtist]
    public let albums: [MusicAlbum]
    public let songs: [MusicSong]
}

/// The Music screen's tabs, in tab order.
/// Its raw value is what `SavedTab.music` keeps.
public enum MusicTab: String, CaseIterable, Sendable {
    case albums, artists, songs, playlists, stations

    public var title: String {
        switch self {
        case .albums: "Albums"
        case .artists: "Artists"
        case .songs: "Songs"
        case .playlists: "Playlists"
        case .stations: "Stations"
        }
    }
}

/// Artist: the header, Popular (the five most played) and the albums, newest first.
public struct ArtistDetail: Equatable, Sendable {
    public let artist: MusicArtist
    public var popular: [MusicSong]
    public let albums: [MusicAlbum]
    /// Every song of the artist, whose plays move Popular.
    public let songIds: Set<UID>
}

/// Album: the header, its songs in disc then track order, and More by the artist.
public struct AlbumDetail: Equatable, Sendable {
    public let album: MusicAlbum
    public let songs: [MusicSong]
    public let moreByArtist: [MusicAlbum]
    /// Track numbers restart per disc, so the list groups by disc.
    public var discs: [Int] { Array(Set(songs.map { $0.discNumber ?? 1 })).sorted() }
}

/// Music Home: Recently played (albums and music playlists) and Recently added albums.
public struct MusicHome: Equatable, Sendable {
    public let recentlyPlayed: [MusicRecent]
    public let recentlyAdded: [MusicAlbum]
}

/// Reads the music catalog for the active profile from the replica, as
/// the server's views let it hear.
@MainActor
public final class MusicModel {
    public let client: Client
    public let replica: Replica
    public let profileId: UID
    /// How long an artist page waits on the server's Popular before ranking by plays held here.
    var popularWait = Duration.seconds(2)

    public init(client: Client, replica: Replica, profileId: UID) {
        self.client = client
        self.replica = replica
        self.profileId = profileId
    }

    public func home(limit: Int = 20) async throws -> MusicHome {
        MusicHome(
            recentlyPlayed: try await recentlyPlayed(limit: limit),
            recentlyAdded: try await albums(sort: .added, limit: limit).items)
    }

    /// Without a kind, albums and music playlists mixed; with one, CarPlay's
    /// 12 most recent for a limited list.
    public func recentlyPlayed(
        kind: Components.Schemas.MusicRecentKind? = nil, limit: Int = 20
    ) async throws -> [MusicRecent] {
        try await read { db, me in try MusicRows.recent(db, me, kind: kind, limit: limit) }
    }

    /// `favorites` keeps the albums starred themselves, not those holding a starred song.
    public func albums(
        sort: MusicAlbumSort = .title, reversed: Bool = false, genreId: UID? = nil, letter: String? = nil,
        favorites: Bool = false,
        onDevice: Set<UID>? = nil, offset: Int? = nil, limit: Int = 100
    ) async throws -> Components.Schemas.MusicAlbumPage {
        let filter = MusicRows.Filter(
            genreId: genreId, letter: letter, albumSort: sort, reversed: reversed, limit: limit,
            offset: offset ?? 0,
            favorites: favorites, onDevice: onDevice)
        return try await read { db, me in
            let (items, next) = try MusicRows.albums(db, me, filter)
            return .init(items: items, nextOffset: next, total: try MusicRows.countAlbums(db, me, filter))
        }
    }

    public func artists(
        genreId: UID? = nil, letter: String? = nil, favorites: Bool = false, onDevice: Set<UID>? = nil,
        offset: Int? = nil, limit: Int = 100
    ) async throws -> Components.Schemas.MusicArtistPage {
        let filter = MusicRows.Filter(
            genreId: genreId, letter: letter, limit: limit, offset: offset ?? 0, favorites: favorites,
            onDevice: onDevice)
        return try await read { db, me in
            let (items, next) = try MusicRows.artists(db, me, filter)
            return .init(items: items, nextOffset: next, total: try MusicRows.countArtists(db, me, filter))
        }
    }

    public func songs(
        sort: MusicSongSort = .title, reversed: Bool = false, genreId: UID? = nil, favorites: Bool = false,
        onDevice: Set<UID>? = nil,
        offset: Int? = nil, limit: Int = 100
    ) async throws -> Components.Schemas.MusicSongPage {
        let filter = MusicRows.Filter(
            genreId: genreId, songSort: sort, reversed: reversed, limit: limit, offset: offset ?? 0,
            favorites: favorites,
            onDevice: onDevice)
        return try await read { db, me in
            let (items, next) = try MusicRows.songs(db, me, filter)
            return .init(items: items, nextOffset: next, total: try MusicRows.countSongs(db, me, filter))
        }
    }

    /// How many albums, artists or songs the profile hears before any filter, as the count's "of 412".
    public func total(_ tab: MusicTab) async throws -> Int {
        try await read { db, me in
            switch tab {
            case .albums: try MusicRows.countAlbums(db, me, .init())
            case .artists: try MusicRows.countArtists(db, me, .init())
            case .songs: try MusicRows.countSongs(db, me, .init())
            case .playlists, .stations: 0
            }
        }
    }

    public func artist(_ id: UID) async throws -> ArtistDetail {
        let (artist, albums, songs) = try await read { db, me in
            (
                try found(MusicRows.artists(db, me, .init(id: id)).0),
                try MusicRows.albums(db, me, .init(artistId: id, albumSort: .year, limit: MusicRows.Filter.all)).0,
                try MusicRows.songs(db, me, .init(artistId: id, limit: MusicRows.Filter.all)).0
            )
        }
        return ArtistDetail(
            artist: artist, popular: try await popular(of: id), albums: albums, songIds: Set(songs.map(\.id)))
    }

    /// Popular is the server's most played across every profile. A server
    /// that has not answered within `popularWait` leaves it to the plays the
    /// replica holds, ranked the same way, so the page opens offline and
    /// never reorders while the server answers late.
    public func popular(of id: UID) async throws -> [MusicSong] {
        let held = try await read { db, me in
            try MusicRows.songs(db, me, .init(artistId: id, songSort: .popular, limit: Self.popular)).0
        }
        return await served(popularOf: id) ?? held
    }

    nonisolated static let popular = 5

    /// The server's Popular, or nil once `popularWait` passes or the call fails.
    private func served(popularOf id: UID) async -> [MusicSong]? {
        let (client, wait) = (client, popularWait)
        return await withTaskGroup(of: [MusicSong]?.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                try? await client.listMusicSongs(query: .init(artistId: id, sort: .popular, limit: Self.popular))
                    .ok.body.json.items
            }
            group.addTask {
                try? await Task.sleep(for: wait)
                return nil
            }
            return await group.next() ?? nil
        }
    }

    public func album(_ id: UID) async throws -> AlbumDetail {
        try await read { db, me in
            let album = try found(MusicRows.albums(db, me, .init(id: id)).0)
            let songs = try MusicRows.songs(db, me, .init(albumId: id, limit: MusicRows.Filter.all)).0
            let more = try MusicRows.albums(db, me, .init(artistId: album.artistId, albumSort: .year, limit: 21)).0
            return AlbumDetail(album: album, songs: songs, moreByArtist: more.filter { $0.id != id })
        }
    }

    /// Every song an artist plays, album by album, for Play and Shuffle on Artist.
    public func songs(byArtist id: UID) async throws -> [MusicSong] {
        try await read { db, me in
            try MusicRows.songs(db, me, .init(artistId: id, songSort: .album, limit: MusicRows.Filter.all)).0
        }
    }

    /// Letters A to Z then #, each with how many albums or artists it files.
    public func letters(of group: MusicLetterGroup) async throws -> [MusicLetterCount] {
        try await read { db, me in try MusicRows.letters(db, me, kind: group == .artists ? "artist" : "album") }
    }

    public func search(_ query: String, limit: Int = 20) async throws -> MusicSearchResult {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return MusicSearchResult(artists: [], albums: [], songs: []) }
        let filter = MusicRows.Filter(query: String(query.prefix(200)), limit: limit)
        return try await read { db, me in
            MusicSearchResult(
                artists: try MusicRows.artists(db, me, filter).0, albums: try MusicRows.albums(db, me, filter).0,
                songs: try MusicRows.songs(db, me, filter).0)
        }
    }

    func read<T: Sendable>(_ body: @escaping @Sendable (Database, UID) throws -> T) async throws -> T {
        let profile = profileId
        return try await call { try await replica.read { try body($0, profile) } }
    }

    private func call<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch { throw AppError.from(error, unauthorized: .signedOut) }
    }
}

/// What a by-id read of the replica found, or the server's not found.
func found<T>(_ rows: [T]) throws -> T {
    guard let first = rows.first else { throw AppError.server("not found") }
    return first
}

/// Every page of a paged listing, in order.
nonisolated(nonsending) func allPages<T>(_ fetch: (Int?) async throws -> ([T], Int?)) async throws -> [T] {
    var all: [T] = []
    var offset: Int?
    repeat {
        let (items, next) = try await fetch(offset)
        all += items
        offset = next
    } while offset != nil
    return all
}

extension Format {
    /// An ffprobe codec name as listeners know it: flac is FLAC, pcm_s16le is PCM.
    public static func codec(_ name: String) -> String {
        String(name.split(separator: "_").first ?? Substring(name)).uppercased()
    }

    /// A song count and total length: `10 songs · 42m`.
    public static func songs(_ count: Int, durationMs: Int64) -> String {
        let songs = Format.count(count, "song")
        return "\(songs) · \(runtime(minutes: Int((durationMs + 30_000) / 60_000)))"
    }
}
