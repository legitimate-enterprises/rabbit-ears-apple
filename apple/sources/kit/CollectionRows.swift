import Foundation
import GRDB
import RabbitEarsAPI

/// Movie collections as the server answers them to the active profile of
/// the device's household for the same rows.
enum CollectionRows {
    /// collection.Order over item: by release date (a bare year before full
    /// dates of that year, undated last), then sort title.
    static let order = """
        \(released) IS NULL, \(released), \(ReplicaRows.sortTitle("item")) COLLATE NOCASE, item.id
        """
    private static let released =
        "COALESCE((SELECT md.release_date FROM item_shown md WHERE md.item_id = item.id),"
        + " CAST(item.parsed_year AS TEXT))"

    /// The `column` profile_collection_art names for collection `c` as the profile `me` is shown it.
    static func art(_ column: String, _ me: String) -> String {
        "(SELECT \(column) FROM profile_collection_art WHERE account_id = \(me) AND collection_id = c.id)"
    }

    /// `unwatched_count` and `in_progress` of collection `c` for the profile `me`, over the movies it may see:
    /// those not marked watched, and whether one has a resume position.
    static func progress(_ me: String) -> String {
        let seen = "cm.item_id IN (SELECT item_id FROM profile_item WHERE account_id = \(me))"
        return """
            (SELECT COUNT(*) FROM collection_movie cm WHERE cm.collection_id = c.id AND \(seen)
                AND NOT EXISTS (SELECT 1 FROM watch_state w WHERE w.account_id = \(me) AND w.item_id = cm.item_id
                    AND w.watched)) AS unwatched_count,
            EXISTS (SELECT 1 FROM collection_movie cm JOIN watch_state w ON w.item_id = cm.item_id
                AND w.account_id = \(me) WHERE cm.collection_id = c.id AND \(seen) AND w.position_ms > 0) AS in_progress
            """
    }

    /// The collections the profile browses, by name, as listCollections:
    /// those holding two or more while metadata comes from TMDB; a kid sees
    /// none holding nothing it may see, nor does an adult hiding kids'
    /// content. `holding` keeps those holding it, as getItem names them, for
    /// a movie the profile may open.
    static func list(_ db: Database, profile: UID, only: UID? = nil, holding: UID? = nil) throws -> [MovieCollection] {
        let seen =
            "(SELECT COUNT(*) FROM collection_movie cm WHERE cm.collection_id = c.id"
            + " AND \(PlaylistRows.seen("cm.item_id")))"
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT c.*, \(seen) AS movie_count, \(progress(":profile")),
                    \(art("poster_url", ":profile")) AS poster_url, \(art("backdrop_url", ":profile")) AS backdrop_url
                FROM collection c, (SELECT browse_mode AS mode FROM profile_audience WHERE account_id = :profile) a
                WHERE (SELECT use_remote FROM metadata_setting)
                    AND (SELECT COUNT(*) FROM collection_movie n WHERE n.collection_id = c.id) >= 2
                    AND (a.mode = 0 OR \(seen) > 0)
                    AND (:id IS NULL OR c.id = :id)
                    AND (:movie IS NULL OR EXISTS (SELECT 1 FROM collection_movie x
                            WHERE x.collection_id = c.id AND x.item_id = :movie)
                        AND EXISTS (SELECT 1 FROM profile_item_open o JOIN item om ON om.id = o.item_id
                            WHERE o.account_id = :profile AND o.item_id = :movie AND om.kind = 'movie'))
                ORDER BY c.name COLLATE NOCASE, c.id
                """, arguments: ["profile": profile, "id": only, "movie": holding])
        return rows.map { collection($0, count: $0["movie_count"]) }
    }

    /// The collections by id, whoever may see them, counting nothing, with
    /// the art `profile` is shown, for a playlist entry to fill in.
    static func collections(_ db: Database, ids: [UID], profile: UID) throws -> [UID: MovieCollection] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT c.*, \(art("poster_url", ":profile")) AS poster_url,
                    \(art("backdrop_url", ":profile")) AS backdrop_url
                FROM collection c WHERE c.id IN (SELECT unhex(value, '-') FROM json_each(:ids))
                """, arguments: ["profile": profile, "ids": ReplicaRows.json(ids)])
        return Dictionary(uniqueKeysWithValues: rows.map { row in (row["id"], collection(row, count: 0)) })
    }

    /// The movies the profile may see in each collection.
    static func movieIds(_ db: Database, profile: UID) throws -> [UID: [UID]] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT cm.collection_id, cm.item_id FROM collection_movie cm WHERE \(PlaylistRows.seen("cm.item_id"))
                """, arguments: ["profile": profile])
        return Dictionary(grouping: rows, by: { $0["collection_id"] as UID }).mapValues { $0.map { $0["item_id"] } }
    }

    /// The collection's movies the profile browses, in release order, as listCollectionMovies answers.
    static func movies(_ db: Database, profile: UID, of id: UID) throws -> [Item] {
        let ids = try UID.fetchAll(
            db,
            sql: """
                SELECT item.id FROM collection_movie cm JOIN item ON item.id = cm.item_id WHERE cm.collection_id = ?
                    AND item.id IN (SELECT item_id FROM profile_item WHERE account_id = ?)
                ORDER BY \(order)
                """, arguments: [id, profile])
        let items = Dictionary(
            uniqueKeysWithValues: try ReplicaRows.items(
                db, "i.id IN (SELECT unhex(value, '-') FROM json_each(?))", [ReplicaRows.json(ids)], for: profile
            ).map { ($0.id, $0) })
        return ids.compactMap { items[$0] }
    }

    private static func collection(_ row: Row, count: Int) -> MovieCollection {
        let overview: String? = row["overview"]
        return MovieCollection(
            id: row["id"], name: row["name"], overview: overview?.isEmpty == false ? overview : nil,
            tmdbId: row["tmdb_id"], movieCount: count, unwatchedCount: row["unwatched_count"] ?? 0,
            inProgress: row["in_progress"] ?? false, posterUrl: row["poster_url"], backdropUrl: row["backdrop_url"],
            createdAt: ReplicaRows.instant(row["created_at"]), modifiedAt: ReplicaRows.instant(row["modified_at"]))
    }
}
