import Foundation
import GRDB
import RabbitEarsAPI
import Synchronization

/// The replica's people as the active profile may see them. Sync writes
/// each table that names a person under a private name; the app reads a
/// view of the table's own name that holds only people `account_visible`
/// pairs with the active profile, so no query, present or future, reads
/// anyone else. This file alone names the private tables, which
/// PeopleVisibilityTests holds every other source to.
///
/// A row naming an unseen person in a `rows` column is left out; an
/// unseen person in a `blank` column reads NULL, in a `zero` column the
/// nil id the server sends where schema 1 has no NULL. Each view writes
/// through to its table by INSTEAD OF triggers that keep a column's
/// hidden value unless the write changes it. SQLite has no UPSERT on a
/// view, so a write to one inserts and updates apart.
enum ReplicaPeople {
    struct Filter {
        var rows: [String] = []
        var blank: [String] = []
        var zero: [String] = []
        /// A further condition a row meets to show.
        var only: String?
    }

    /// The active profile, which a replica shares with each of its connections' `viewerFunction`.
    final class Viewer: Sendable {
        let id = Mutex<UID?>(nil)
    }

    /// The SQL function that answers the active profile's id, or NULL with none.
    static let viewerFunction = "active_profile"

    static let filters: [String: Filter] = [
        "account": Filter(rows: ["id"], blank: ["created_by", "modified_by"]),
        "account_card": Filter(rows: ["id"]),
        "friend_card": Filter(rows: ["id"]),
        "account_visible": Filter(rows: ["account_id"], only: "profile_id = \(viewerFunction)()"),
        "household": Filter(blank: ["adult_id", "created_by", "modified_by"], only: "id IN \(households)"),
        "household_member": Filter(rows: ["account_id"]),
        "adult_link": Filter(rows: ["a_id", "b_id"]),
        "friendship": Filter(rows: ["a_id", "b_id"]),
        "friend_request": Filter(rows: ["from_id"]),
        "friend_request_in": Filter(rows: ["from_id", "to_id"]),
        "friend_request_decline": Filter(rows: ["account_id"]),
        "profile_offer": Filter(rows: ["profile_id", "from_id"], blank: ["to_id", "created_by", "modified_by"]),
        "profile_offer_in": Filter(rows: ["profile_id", "from_id", "to_id"]),
        "profile_offer_decline": Filter(rows: ["account_id"]),
        "playlist_share": Filter(rows: ["account_id"]),
        "watch_state": Filter(rows: ["account_id"]),
        "favorite": Filter(rows: ["account_id"]),
        "favorite_playlist": Filter(rows: ["account_id"]),
        "favorite_collection": Filter(rows: ["account_id"]),
        "playlist_progress": Filter(rows: ["account_id"]),
        "collection_progress": Filter(rows: ["account_id"]),
        "home_row": Filter(rows: ["account_id"]),
        "account_allow": Filter(rows: ["account_id"]),
        "download": Filter(blank: ["account_id", "created_by", "modified_by"]),
        "playlist": Filter(blank: ["owner_id", "created_by", "modified_by"], zero: ["account_id"]),
        "playlist_entry": Filter(blank: ["created_by", "modified_by"]),
        "station": Filter(blank: ["owner_id", "created_by", "modified_by"], zero: ["account_id"]),
        "occasion": Filter(blank: ["created_by", "modified_by"]),
    ]

    /// Shipped views that name a person, each with the filtered views it
    /// reads its people from, which the server's views name in place of
    /// their tables; so each shows only whom those show.
    static let derived: [String: String] = [
        "membership": "reads account and household_member",
        "playlist_reach": "reads playlist_share and membership",
        "profile_audience": "reads account",
        "profile_home_row": "reads account and home_row",
        "profile_art": "reads profile_audience",
        "profile_collection_art": "reads profile_audience",
        "profile_item": "reads profile_audience and account_allow",
        "profile_item_open": "reads profile_audience and account_allow",
        "profile_playlist": "reads profile_audience, playlist and playlist_reach",
        "profile_station": "reads profile_audience and station",
    ]

    /// The name sync writes `table` under.
    static func stored(_ table: String) -> String { filters[table] == nil ? table : "unfiltered_\(table)" }

    /// Who the active profile sees: itself and whom account_visible pairs
    /// with it; with no profile active, the household's own profiles.
    static let seen = """
        (SELECT \(viewerFunction)() WHERE \(viewerFunction)() IS NOT NULL
            UNION ALL SELECT account_id FROM unfiltered_account_visible WHERE profile_id = \(viewerFunction)()
            UNION ALL SELECT id FROM unfiltered_account WHERE \(viewerFunction)() IS NULL)
        """

    /// The households of whom the active profile sees.
    static let households = """
        (SELECT household_id FROM unfiltered_household_member WHERE account_id IN \(seen)
            UNION SELECT household_id FROM unfiltered_account WHERE id IN \(seen)
            UNION SELECT household_id FROM unfiltered_account_card WHERE id IN \(seen))
        """

    /// The nil id, 00000000-0000-7000-8000-000000000000, which schema 1 sends for an owner where it has none.
    static let nilId = "x'00000000000070008000000000000000'"

    /// Makes `viewer` answer `viewerFunction` on the connection.
    static func register(_ db: Database, viewer: @escaping @Sendable () -> UID?) {
        db.add(
            function: DatabaseFunction(viewerFunction, argumentCount: 0, pure: false) { _ in
                viewer()?.databaseValue
            })
    }

    /// Moves each filtered table that is still a table under its private
    /// name, then makes its view and triggers; a replica already moved is
    /// left as it is. The server's views name the tables, and keep naming
    /// them, so they read the filtered views. True when any moved.
    @discardableResult
    static func install(_ db: Database) throws -> Bool {
        let tables = try Set(String.fetchAll(db, sql: "SELECT name FROM sqlite_schema WHERE type = 'table'"))
        let moving = filters.keys.filter(tables.contains).sorted()
        guard !moving.isEmpty else { return false }
        try db.execute(sql: "PRAGMA legacy_alter_table = ON")
        defer { try? db.execute(sql: "PRAGMA legacy_alter_table = OFF") }
        for table in moving {
            try db.execute(sql: "ALTER TABLE \(table) RENAME TO \(stored(table))")
        }
        for table in moving {
            try view(table, db)
        }
        return true
    }

    private static func view(_ table: String, _ db: Database) throws {
        let filter = filters[table] ?? Filter()
        let raw = stored(table)
        let columns = try Row.fetchAll(
            db, sql: "SELECT name, pk FROM pragma_table_info(?, 'main') ORDER BY cid", arguments: [raw]
        ).map { (name: $0["name"] as String, pk: $0["pk"] as Int) }
        let key = columns.filter { $0.pk > 0 }.sorted { $0.pk < $1.pk }.map(\.name)
        let names = columns.map(\.name)
        let shown = names.map { name in
            if filter.blank.contains(name) { return "CASE WHEN \(name) IN \(seen) THEN \(name) END AS \(name)" }
            if filter.zero.contains(name) {
                return "CASE WHEN \(name) IN \(seen) THEN \(name) ELSE \(nilId) END AS \(name)"
            }
            return name
        }
        let conditions =
            filter.rows.filter(names.contains).map { "(\($0) IS NULL OR \($0) IN \(seen))" }
            + (filter.only.map { [$0] } ?? [])
        let matchesOld = key.map { "\($0) = OLD.\($0)" }.joined(separator: " AND ")
        let kept = names.map { "\($0) = CASE WHEN NEW.\($0) IS OLD.\($0) THEN \($0) ELSE NEW.\($0) END" }
        try db.execute(
            sql: """
                CREATE VIEW \(table) AS SELECT \(shown.joined(separator: ", ")) FROM \(raw)
                    \(conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND "));
                CREATE TRIGGER \(table)_insert INSTEAD OF INSERT ON \(table) BEGIN
                    INSERT INTO \(raw) (\(names.joined(separator: ", ")))
                        VALUES (\(names.map { "NEW.\($0)" }.joined(separator: ", ")));
                END;
                CREATE TRIGGER \(table)_update INSTEAD OF UPDATE ON \(table) BEGIN
                    UPDATE \(raw) SET \(kept.joined(separator: ", ")) WHERE \(matchesOld);
                END;
                CREATE TRIGGER \(table)_delete INSTEAD OF DELETE ON \(table) BEGIN
                    DELETE FROM \(raw) WHERE \(matchesOld);
                END;
                """)
    }
}
