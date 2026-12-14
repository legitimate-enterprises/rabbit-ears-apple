import Foundation
import GRDB
import RabbitEarsAPI

/// The music listings as the server's item.Repo pages them (Artists,
/// Albums, Songs, Letters) over the replica's music views, for one profile:
/// what profile_item lets it hear, counted clean while it is a kid.
enum MusicRows {
    /// item.MusicFilter: nil is no constraint, and a sort nil is the listing's default.
    struct Filter {
        var artistId: UID?
        var albumId: UID?
        var genreId: UID?
        var id: UID?
        var letter: String?
        var query: String?
        var albumSort: MusicAlbumSort?
        var songSort: MusicSongSort?
        var reversed = false
        var limit = 100
        var offset = 0
        /// Only the profile's favorites; the server's listings take no such filter.
        var favorites = false
        /// Only these, as the Downloaded filter keeps; nil is no constraint.
        var onDevice: Set<UID>?
        /// A limit that reads every row.
        static let all = Int.max - 1

        /// Those of `sql`'s named parameters, as SQLite takes no others.
        func arguments(_ profile: UID, for sql: String) -> StatementArguments {
            let all: [String: (any DatabaseValueConvertible)?] = [
                "me": profile, "artist": artistId, "album": albumId, "genre": genreId, "id": id, "letter": letter,
                "q": query, "limit": limit, "offset": offset, "favorites": favorites,
                "onDevice": onDevice.map { ReplicaRows.json($0) },
            ]
            return StatementArguments(all.filter { sql.contains(":\($0.key)") })
        }
    }

    static func artists(_ db: Database, _ profile: UID, _ filter: Filter) throws -> ([MusicArtist], Int?) {
        let by = "\(sortKey("a")), a.id"
        let rows = try page(
            db, profile, filter,
            """
            SELECT a.id, a.library_id, a.parsed_title, a.sort_title, a.added_at,
                \(ReplicaRows.art("poster_url", "a.id", ":me")) AS poster_url,
                CASE WHEN k.mode THEN m.clean_album_count ELSE m.album_count END AS album_count,
                CASE WHEN k.mode THEN m.clean_song_count ELSE m.song_count END AS song_count
            """ + " \(artistsFrom(filter)) ORDER BY \(order(filter, "a", by))")
        let extras = try extras(db, rows.0)
        return (rows.0.map { artist($0, extras[$0["id"]]) }, rows.1)
    }

    /// An artist row: id, library_id, parsed_title, sort_title, added_at, album_count, song_count, poster_url.
    static func artist(_ row: Row, _ extras: Extras?) -> MusicArtist {
        let sortTitle: String? = row["sort_title"]
        var artist = MusicArtist(
            id: row["id"], libraryId: row["library_id"], name: row["parsed_title"],
            sortName: sortTitle?.isEmpty == false ? sortTitle! : row["parsed_title"],
            albumCount: row["album_count"], songCount: row["song_count"], overview: extras?.overview,
            genres: extras?.genres ?? [], musicBrainzId: extras?.mbid, addedAt: ReplicaRows.instant(row["added_at"]))
        artist.posterUrl = row["poster_url"]
        return artist
    }

    static func countArtists(_ db: Database, _ profile: UID, _ filter: Filter) throws -> Int {
        try count(db, profile, filter, artistsFrom(filter))
    }

    /// Without `lastPlayedAt`: the profile's plays are not in the replica.
    static func albums(_ db: Database, _ profile: UID, _ filter: Filter) throws -> ([MusicAlbum], Int?) {
        let by =
            switch filter.albumSort ?? .title {
            case .artist: "\(sortKey("ar")), al.parsed_year, \(sortKey("al")), al.id"
            case .year: "al.parsed_year IS NULL, al.parsed_year DESC, \(sortKey("al")), al.id"
            case .added: "al.added_at DESC, al.id DESC"
            case .title, .unknown: "\(sortKey("al")), al.id"
            }
        let rows = try page(
            db, profile, filter,
            """
            SELECT al.id, al.library_id, al.parent_id, al.parsed_title, al.parsed_year, al.added_at, m.artist_name,
                \(ReplicaRows.art("poster_url", "al.id", ":me")) AS poster_url,
                CASE WHEN k.mode THEN m.clean_song_count ELSE m.song_count END AS song_count,
                CASE WHEN k.mode THEN m.clean_duration_ms ELSE m.duration_ms END AS duration_ms, m.lossless
            """ + " \(albumsFrom(filter)) ORDER BY \(order(filter, "al", by))")
        let extras = try extras(db, rows.0)
        return (rows.0.map { album($0, extras[$0["id"]]) }, rows.1)
    }

    /// An album row: id, library_id, parent_id, parsed_title, parsed_year, added_at, artist_name, song_count,
    /// duration_ms, lossless, poster_url.
    static func album(_ row: Row, _ extras: Extras?) -> MusicAlbum {
        var album = MusicAlbum(
            id: row["id"], libraryId: row["library_id"], artistId: row["parent_id"], artistName: row["artist_name"],
            title: row["parsed_title"], year: row["parsed_year"], songCount: row["song_count"],
            durationMs: row["duration_ms"], lossless: row["lossless"], overview: extras?.overview,
            genres: extras?.genres ?? [], musicBrainzId: extras?.mbid, addedAt: ReplicaRows.instant(row["added_at"]))
        album.posterUrl = row["poster_url"]
        return album
    }

    static func countAlbums(_ db: Database, _ profile: UID, _ filter: Filter) throws -> Int {
        try count(db, profile, filter, albumsFrom(filter))
    }

    /// With an album and no sort, in disc then track order. "popular" counts
    /// the plays of the profiles the replica holds, not the server's every profile.
    static func songs(_ db: Database, _ profile: UID, _ filter: Filter) throws -> ([MusicSong], Int?) {
        let track = "COALESCE(s.disc_number, 1), s.track_number IS NULL, s.track_number, \(sortKey("s")), s.id"
        let by =
            switch filter.songSort {
            case .title?: "\(sortKey("s")), s.id"
            case .artist?:
                "COALESCE(pa.sort_title, pa.parsed_title, ar.sort_title, ar.parsed_title) COLLATE NOCASE, "
                    + "\(sortKey("al")), al.id, \(track)"
            case .album?: "\(sortKey("al")), al.id, \(track)"
            case .added?: "s.added_at DESC, s.id DESC"
            case .popular?:
                "(SELECT COALESCE(SUM(w.play_count), 0) FROM watch_state w WHERE w.item_id = s.id) DESC, "
                    + "\(sortKey("s")), s.id"
            case nil, .unknown?: filter.albumId != nil ? track : "\(sortKey("s")), s.id"
            }
        let rows = try page(
            db, profile, filter,
            "SELECT \(songColumns(":me")) \(songsFrom(filter)) ORDER BY \(order(filter, "s", by))")
        return (rows.0.map(song), rows.1)
    }

    /// The columns a song row maps from, `s` the song's item and `m` its music_song, its art as the
    /// profile bound at `me` is shown it.
    static func songColumns(_ me: String) -> String {
        """
        \(ReplicaRows.art("poster_url", "s.id", me)) AS poster_url, s.id, s.library_id, s.parent_id, s.parsed_title,
            s.disc_number, s.track_number, m.album_title, m.album_artist_id, m.performer_id, m.artist_name,
            m.duration_ms, m.year, m.codec, m.unavailable
        """
    }

    static func song(_ row: Row) -> MusicSong {
        let codec: String? = row["codec"]
        var song = MusicSong(
            id: row["id"], libraryId: row["library_id"], albumId: row["parent_id"],
            albumTitle: row["album_title"], albumArtistId: row["album_artist_id"],
            artistId: row["performer_id"], artistName: row["artist_name"], title: row["parsed_title"],
            discNumber: row["disc_number"], trackNumber: row["track_number"], durationMs: row["duration_ms"],
            year: row["year"], codec: codec?.isEmpty == false ? codec : nil, lossless: lossless(codec ?? ""),
            unavailable: (row["unavailable"] as Bool) ? true : nil)
        song.posterUrl = row["poster_url"]
        return song
    }

    static func countSongs(_ db: Database, _ profile: UID, _ filter: Filter) throws -> Int {
        try count(db, profile, filter, songsFrom(filter))
    }

    /// How many albums or artists (`kind`) the profile hears under each letter, A to Z then #.
    static func letters(_ db: Database, _ profile: UID, kind: String) throws -> [MusicLetterCount] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT \(letterOf("i")) AS letter, COUNT(*) AS n FROM item i
                WHERE i.kind = ? AND i.id IN (SELECT item_id FROM profile_item WHERE account_id = ?) GROUP BY letter
                """, arguments: [kind, profile]
        )
        .map { MusicLetterCount(letter: $0["letter"], count: $0["n"]) }
        .sorted { ($0.letter == "#" ? 1 : 0, $0.letter) < ($1.letter == "#" ? 1 : 0, $1.letter) }
    }

    /// The genres the profile hears something of in a music library, as listGenres answers each library's.
    static func genres(_ db: Database, _ profile: UID) throws -> [Genre] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT DISTINCT g.id, g.name, g.tmdb_id FROM genre g JOIN item_genre_shown ig ON ig.genre_id = g.id
                    JOIN item i ON i.id = ig.item_id JOIN library l ON l.id = i.library_id
                WHERE l.kind = 'music' AND i.id IN (SELECT item_id FROM profile_item WHERE account_id = ?)
                """, arguments: [profile]
        ).map { Genre(id: $0["id"], name: $0["name"], tmdbId: $0["tmdb_id"]) }
    }

    /// mediafile.Lossless.
    static func lossless(_ codec: String) -> Bool {
        ["flac", "alac", "wavpack"].contains(codec) || codec.hasPrefix("pcm_")
    }

    /// listRecentlyPlayedMusic: the server ranks by playback sessions, which
    /// the replica lacks, so a song's last play in watch_state stands in; a
    /// station's play writes neither. A song counts for its album and its
    /// artists, a music playlist of the profile's own for itself, and a kid
    /// gets albums only, of what it may hear.
    static func recent(
        _ db: Database, _ profile: UID, kind: Components.Schemas.MusicRecentKind?, limit: Int
    ) throws -> [MusicRecent] {
        let kid =
            try String.fetchOne(db, sql: "SELECT kind FROM account WHERE id = ?", arguments: [profile])
            .flatMap(Components.Schemas.AccountKind.init(rawValue:)) == .kid
        let kind = kind ?? (kid ? .album : nil)
        if kid && kind == .playlist { return [] }
        let songs = "FROM watch_state w JOIN item s ON s.id = w.item_id"
        let played = "w.account_id = :me AND s.kind = 'song' AND w.last_played_at IS NOT NULL"
        let heard = "IN (SELECT item_id FROM profile_item WHERE account_id = :me)"
        let album = """
            SELECT 'album' AS kind, s.parent_id AS id, MAX(w.last_played_at) AS at \(songs)
            WHERE \(played) AND s.parent_id \(heard) GROUP BY s.parent_id
            """
        let artist = """
            SELECT 'artist' AS kind, a AS id, MAX(at) AS at FROM (
                SELECT al.parent_id AS a, w.last_played_at AS at \(songs) JOIN item al ON al.id = s.parent_id
                WHERE \(played)
                UNION ALL SELECT s.artist_id, w.last_played_at \(songs) WHERE \(played) AND s.artist_id IS NOT NULL)
            WHERE a \(heard) GROUP BY a
            """
        let playlist = """
            SELECT 'playlist' AS kind, id, last_played_at AS at FROM playlist
            WHERE account_id = :me AND kind = 'music' AND NOT station_owned AND last_played_at IS NOT NULL
            """
        let parts: [Components.Schemas.MusicRecentKind: String] = [.album: album, .artist: artist, .playlist: playlist]
        let union = kind.flatMap { parts[$0] } ?? "\(album) UNION ALL \(playlist)"
        let rows = try Row.fetchAll(
            db, sql: "SELECT * FROM (\(union)) ORDER BY at DESC, id LIMIT :limit",
            arguments: ["me": profile, "limit": limit])
        let kindOf = { (row: Row) in Components.Schemas.MusicRecentKind(rawValue: row["kind"]) }
        func only(_ kind: Components.Schemas.MusicRecentKind) -> Filter {
            Filter(limit: Filter.all, onDevice: Set(rows.filter { kindOf($0) == kind }.map { $0["id"] as UID }))
        }
        let albums = Dictionary(uniqueKeysWithValues: try albums(db, profile, only(.album)).0.map { ($0.id, $0) })
        let artists = Dictionary(uniqueKeysWithValues: try artists(db, profile, only(.artist)).0.map { ($0.id, $0) })
        return try rows.compactMap { row in
            let (id, at): (UID, Date) = (row["id"], ReplicaRows.instant(row["at"]))
            switch kindOf(row) {
            case .album?: return albums[id].map { MusicRecent(kind: .album, playedAt: at, album: $0) }
            case .artist?: return artists[id].map { MusicRecent(kind: .artist, playedAt: at, artist: $0) }
            default:
                return try PlaylistRows.playlist(db, profile: profile, id: id).map {
                    MusicRecent(kind: .playlist, playedAt: at, playlist: $0)
                }
            }
        }
    }

    private static func artistsFrom(_ filter: Filter) -> String {
        """
        FROM item a JOIN music_artist m ON m.item_id = a.id JOIN profile_audience k ON k.account_id = :me
        WHERE a.kind = 'artist' AND \(common("a", "a"))
        """
    }

    private static func albumsFrom(_ filter: Filter) -> String {
        """
        FROM item al JOIN music_album m ON m.item_id = al.id JOIN item ar ON ar.id = al.parent_id
            JOIN profile_audience k ON k.account_id = :me
        WHERE al.kind = 'album' AND (:artist IS NULL OR al.parent_id = :artist) AND \(common("al", "al"))
        """
    }

    private static func songsFrom(_ filter: Filter) -> String {
        """
        FROM item s JOIN music_song m ON m.item_id = s.id JOIN item al ON al.id = s.parent_id
            JOIN item ar ON ar.id = al.parent_id LEFT JOIN item pa ON pa.id = s.artist_id
        WHERE s.kind = 'song' AND (:artist IS NULL OR al.parent_id = :artist OR s.artist_id = :artist)
            AND (:album IS NULL OR s.parent_id = :album) AND \(common("s", "al"))
        """
    }

    /// The server's common over `alias`: genre on it or on `album`; letter; query; id; and what the profile hears.
    private static func common(_ alias: String, _ album: String) -> String {
        """
        \(alias).id IN (SELECT item_id FROM profile_item WHERE account_id = :me)
            AND (:genre IS NULL OR EXISTS (SELECT 1 FROM item_genre_shown ig
                WHERE ig.item_id IN (\(alias).id, \(album).id) AND ig.genre_id = :genre))
            AND (:letter IS NULL OR \(letterOf(alias)) = :letter)
            AND (:q IS NULL OR instr(lower(\(alias).parsed_title), lower(:q)) > 0)
            AND (:id IS NULL OR \(alias).id = :id)
            AND (NOT :favorites OR \(alias).id IN (SELECT item_id FROM favorite WHERE account_id = :me))
            AND (:onDevice IS NULL OR \(alias).id IN (SELECT unhex(value, '-') FROM json_each(:onDevice)))
        """
    }

    private static func sortKey(_ alias: String) -> String {
        "COALESCE(\(alias).sort_title, \(alias).parsed_title) COLLATE NOCASE"
    }

    private static func letterOf(_ alias: String) -> String {
        let first = "upper(substr(COALESCE(\(alias).sort_title, \(alias).parsed_title), 1, 1))"
        return "CASE WHEN \(first) BETWEEN 'A' AND 'Z' THEN \(first) ELSE '#' END"
    }

    /// A query's prefix matches first unless a sort was asked for.
    private static func order(_ filter: Filter, _ alias: String, _ by: String) -> String {
        let by = filter.reversed ? ReplicaRows.reversed(by) : by
        return filter.query != nil && filter.albumSort == nil && filter.songSort == nil
            ? "instr(lower(\(alias).parsed_title), lower(:q)) != 1, \(by)" : by
    }

    /// One page, and where the next starts when there is more.
    private static func page(_ db: Database, _ profile: UID, _ filter: Filter, _ query: String) throws -> (
        [Row], Int?
    ) {
        var asked = filter
        asked.limit += 1
        let sql = "\(query) LIMIT :limit OFFSET :offset"
        let rows = try Row.fetchAll(db, sql: sql, arguments: asked.arguments(profile, for: sql))
        guard rows.count > filter.limit else { return (rows, nil) }
        return (Array(rows.prefix(filter.limit)), filter.offset + filter.limit)
    }

    private static func count(_ db: Database, _ profile: UID, _ filter: Filter, _ from: String) throws -> Int {
        let sql = "SELECT COUNT(*) \(from)"
        return try Int.fetchOne(db, sql: sql, arguments: filter.arguments(profile, for: sql)) ?? 0
    }

    struct Extras {
        var overview: String?
        var mbid: String?
        var genres: [Genre] = []
    }

    /// The provider facts and genres the server adds to artists and albums, by item.
    static func extras(_ db: Database, _ rows: [Row]) throws -> [UID: Extras] {
        let ids = ReplicaRows.json(rows.map { $0["id"] as UID })
        var out: [UID: Extras] = [:]
        for row in try Row.fetchAll(
            db,
            sql: """
                SELECT item_id, overview, status, external_id FROM item_shown
                WHERE item_id IN (SELECT unhex(value, '-') FROM json_each(?))
                """, arguments: [ids])
        {
            let overview: String? = row["overview"]
            let external: String? = row["external_id"]
            out[row["item_id"]] = Extras(
                overview: overview?.isEmpty == false ? overview : nil,
                mbid: (row["status"] as String?) == "matched" && external?.isEmpty == false ? external : nil)
        }
        for row in try Row.fetchAll(
            db,
            sql: """
                SELECT ig.item_id, g.id, g.name, g.tmdb_id FROM genre g JOIN item_genre_shown ig ON ig.genre_id = g.id
                WHERE ig.item_id IN (SELECT unhex(value, '-') FROM json_each(?)) ORDER BY g.name
                """, arguments: [ids])
        {
            out[row["item_id"], default: Extras()].genres.append(
                Genre(id: row["id"], name: row["name"], tmdbId: row["tmdb_id"]))
        }
        return out
    }
}
