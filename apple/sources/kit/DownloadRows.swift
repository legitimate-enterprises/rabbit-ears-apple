import Foundation
import GRDB
import RabbitEarsAPI

/// The titles a download target stands for to a profile, read from the
/// replica as the server expands one playlist entry (playlist.Branches), of
/// what the profile may open.
enum DownloadRows {
    struct Title: Equatable, Sendable {
        let itemId: UID
        /// Named only for a movie or episode asked for with one; nil plays the default.
        let editionId: UID?
        let libraryId: UID
        let kind: DownloadTitle.KindPayload
    }

    /// In play order, once each; nil when the profile may not see the target.
    static func titles(of target: DownloadTarget, profile: UID, _ db: Database) throws -> [Title]? {
        let arguments: StatementArguments = ["id": target.id, "profile": profile]
        let ids: [(UID, UID?)]
        switch target.scope {
        case .item:
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS (\(open("(:id)")))", arguments: arguments) == true
            else { return nil }
            ids = try Row.fetchAll(db, sql: item, arguments: arguments).map { ($0["item_id"], nil) }
        case .collection:
            ids = try Row.fetchAll(db, sql: collection, arguments: arguments).map { ($0["item_id"], nil) }
            if ids.isEmpty { return nil }
        case .playlist:
            guard try PlaylistRows.playlist(db, profile: profile, id: target.id) != nil else { return nil }
            ids = try Row.fetchAll(
                db,
                sql: """
                    SELECT r.item_id, r.edition_id FROM playlist_row r
                    WHERE r.playlist_id = :id AND r.item_id IN (\(open("")))
                    ORDER BY r.seq
                    """, arguments: arguments
            ).map { ($0["item_id"], $0["edition_id"]) }
        }
        let rows = try Row.fetchAll(
            db, sql: "SELECT id, library_id, kind FROM item WHERE id IN (SELECT unhex(value, '-') FROM json_each(?))",
            arguments: [ReplicaRows.json(ids.map(\.0))])
        let items = Dictionary(rows.map { ($0["id"] as UID, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UID>()
        return ids.compactMap { id, edition in
            guard seen.insert(id).inserted, let row = items[id],
                let kind = DownloadTitle.KindPayload(rawValue: row["kind"])
            else { return nil }
            let single = target.scope == .item && id == target.id
            return Title(
                itemId: id, editionId: single ? target.editionId : edition, libraryId: row["library_id"], kind: kind)
        }
    }

    /// The items `ids` names that the profile bound at :profile may open.
    private static func open(_ ids: String) -> String {
        let only = ids.isEmpty ? "" : " AND item_id IN \(ids)"
        return "SELECT item_id FROM profile_item_open WHERE account_id = :profile\(only)"
    }

    /// A movie, episode, song or video stands for itself; a channel for its
    /// videos by publish date, oldest first; a show or season for its
    /// episodes, a show's by season with specials last; an album for its
    /// songs by disc and track; an artist for its albums' songs, newest
    /// album first, and the songs it performs on other albums.
    private static let item = """
        WITH x(item_id, k1, k2, k3, k4, k5, k6, k7, k8) AS (
            SELECT i.id, 0, 0, '', 0, 0, 0, 0, '' FROM item i
            WHERE i.id = :id AND i.kind IN ('movie', 'episode', 'song', 'video')
            UNION ALL
            SELECT v.id, p.at IS NULL, COALESCE(p.at, 0), '', v.added_at, 0, 0, 0, '' FROM item v
            LEFT JOIN (SELECT item_id, MAX(published_at) AS at FROM item_metadata GROUP BY item_id) p
                ON p.item_id = v.id
            WHERE v.parent_id = :id AND v.kind = 'video'
            UNION ALL
            SELECT ep.id, COALESCE(se.season_number, 0) = 0, se.season_number, '', se.id, 0, 0, ep.episode_number, ''
            FROM item se JOIN item ep ON ep.parent_id = se.id AND ep.kind = 'episode'
            WHERE se.parent_id = :id AND se.kind = 'season'
            UNION ALL
            SELECT ep.id, 0, 0, '', 0, 0, 0, ep.episode_number, '' FROM item ep
            WHERE ep.parent_id = :id AND ep.kind = 'episode'
            UNION ALL
            SELECT s.id, 0, 0, '', 0, COALESCE(s.disc_number, 1), s.track_number IS NULL, s.track_number,
                COALESCE(s.sort_title, s.parsed_title)
            FROM item s WHERE s.parent_id = :id AND s.kind = 'song'
            UNION ALL
            SELECT s.id, al.parsed_year IS NULL, -al.parsed_year, COALESCE(al.sort_title, al.parsed_title), al.id,
                COALESCE(s.disc_number, 1), s.track_number IS NULL, s.track_number,
                COALESCE(s.sort_title, s.parsed_title)
            FROM item al JOIN item s ON s.parent_id = al.id AND s.kind = 'song'
            WHERE al.parent_id = :id AND al.kind = 'album'
            UNION ALL
            SELECT s.id, al.parsed_year IS NULL, -al.parsed_year, COALESCE(al.sort_title, al.parsed_title), al.id,
                COALESCE(s.disc_number, 1), s.track_number IS NULL, s.track_number,
                COALESCE(s.sort_title, s.parsed_title)
            FROM item s JOIN item al ON al.id = s.parent_id AND al.parent_id != :id
            WHERE s.artist_id = :id AND s.kind = 'song'
        )
        SELECT item_id FROM x WHERE item_id IN (\(open("")))
        ORDER BY k1, k2, k3 COLLATE NOCASE, k4, k5, k6, k7, k8 COLLATE NOCASE, item_id
        """

    /// A collection's movies by release date, undated last, then title.
    private static let collection = """
        SELECT item.id AS item_id FROM collection_movie cm JOIN item ON item.id = cm.item_id
        WHERE cm.collection_id = :id AND item.id IN (\(open("")))
        ORDER BY COALESCE((SELECT md.release_date FROM item_shown md WHERE md.item_id = item.id),
            CAST(item.parsed_year AS TEXT), '~'), item.sort_title COLLATE NOCASE, item.id
        """
}
