import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// The replica's people views: whom each shows is whom account_visible
/// pairs with the active profile, and nobody else's id is anywhere.
@MainActor
final class PeopleViewsTests: XCTestCase {
    var fixture: ReplicaFixture!
    var replica: Replica!
    /// Another household's adult, Avery's friend, whom Blake does not see.
    let charlie = UID.n(30)

    override func setUp() async throws {
        fixture = ReplicaFixture()
        let charlie = charlie
        replica = try fixture.v1 { db in
            try db.member(1, "Avery")
            try db.member(2, "Blake")
            try db.card(charlie, "Charlie", household: 9)
            try db.sees(1, charlie)
            let (home, away, avery, mix, own) = (UID.n(7), UID.n(9), UID.n(1), UID.n(50), UID.n(51))
            try db.execute(
                sql: "INSERT INTO household(id, name, adult_id, created_at, modified_at) VALUES (?, 'Home', ?, 0, 0)",
                arguments: [home, avery])
            try db.execute(
                sql: "INSERT INTO household(id, name, adult_id, created_at, modified_at) VALUES (?, 'Away', ?, 0, 0)",
                arguments: [away, charlie])
            try db.execute(sql: "INSERT INTO friend_card VALUES (?, 'charlie@example.com')", arguments: [charlie])
            try db.execute(sql: "INSERT INTO friendship VALUES (?, ?, 0)", arguments: [avery, charlie])
            for (id, owner, name) in [(mix, charlie, "Charlie mix"), (own, avery, "Avery mix")] {
                try db.execute(
                    sql: """
                        INSERT INTO playlist(id, account_id, owner_id, name, kind, created_at, modified_at, created_by,
                            modified_by, station_owned) VALUES (?1, ?2, ?2, ?3, 'video', 0, 0, ?2, ?2, 0)
                        """, arguments: [id, owner, name])
            }
            try db.share(mix, with: avery, "read")
            try db.share(own, with: charlie, "read")
            try db.execute(sql: "INSERT INTO household_member VALUES (?, ?)", arguments: [away, charlie])
            try db.householdShare(own, with: away, "read")
            for (table, column, container) in [
                ("playlist_progress", "playlist_id", mix), ("favorite_playlist", "playlist_id", mix),
                ("collection_progress", "collection_id", UID.n(60)),
                ("favorite_collection", "collection_id", UID.n(60)),
            ] {
                try db.execute(
                    sql: "INSERT INTO \(table) (account_id, \(column)) VALUES (?, ?)", arguments: [charlie, container])
            }
        }
    }

    override func tearDown() {
        fixture.remove()
    }

    func rows(_ sql: String) async throws -> [String] {
        try await replica.read { db in
            try Row.fetchAll(db, sql: sql).map { row in
                row.databaseValues.map { value in
                    switch value.storage {
                    case .null: "nil"
                    case .int64(let number): "\(number)"
                    case .double(let number): "\(number)"
                    case .string(let text): text
                    // A uid.N id reads as its n.
                    case .blob(let data):
                        UID.fromDatabaseValue(value).flatMap { Int($0.description.suffix(12), radix: 16) }
                            .map(String.init) ?? "\(data)"
                    }
                }.joined(separator: " ")
            }
        }
    }

    func testSwitchingProfileChangesWhomTheViewsShow() async throws {
        replica.viewer = 1
        try await expect("SELECT id FROM account_card ORDER BY id", ["1", "2", "30"])
        try await expect("SELECT id FROM friend_card", ["30"])
        try await expect("SELECT a_id, b_id FROM friendship", ["1 30"])
        try await expect("SELECT id, adult_id FROM household ORDER BY id", ["7 1", "9 30"])
        try await expect("SELECT owner_id, created_by FROM playlist WHERE name = 'Charlie mix'", ["30 30"])
        try await expect("SELECT playlist_id, account_id FROM playlist_share ORDER BY playlist_id", ["50 1", "51 30"])

        replica.viewer = 2
        try await expect("SELECT id FROM account_card ORDER BY id", ["1", "2"])
        try await expect("SELECT id FROM friend_card", [])
        try await expect("SELECT a_id, b_id FROM friendship", [])
        try await expect("SELECT profile_id, account_id FROM account_visible", ["2 1"])
        try await expect("SELECT id, adult_id FROM household ORDER BY id", ["7 1"])
        try await expect(
            "SELECT account_id, owner_id, created_by, modified_by FROM playlist WHERE name = 'Charlie mix'",
            ["0 nil nil nil"], "an owner unseen is blanked, account_id to the nil id")
        try await expect("SELECT playlist_id, account_id FROM playlist_share ORDER BY playlist_id", ["50 1"])

        replica.viewer = nil
        try await expect("SELECT id FROM account ORDER BY id", ["1", "2"], "Who’s watching sees the household")
        try await expect("SELECT id FROM account_card ORDER BY id", ["1", "2"])
        try await expect("SELECT account_id FROM account_visible", [])
    }

    func testAPersonTheActiveProfileDoesNotSeeIsInNoTableOrViewTheAppReads() async throws {
        replica.viewer = 2
        let charlie = charlie
        let holding = try await replica.read { db in
            let names = try String.fetchAll(
                db,
                sql: """
                    SELECT name FROM sqlite_schema WHERE type IN ('table', 'view') AND name NOT LIKE 'unfiltered%'
                        AND name NOT LIKE 'sqlite%' AND name NOT LIKE 'fts%'
                    """)
            XCTAssertGreaterThan(names.count, 60)
            return try names.flatMap { name in
                try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info(?)", arguments: [name]).filter {
                    try Bool.fetchOne(
                        db, sql: "SELECT EXISTS (SELECT 1 FROM \"\(name)\" WHERE \"\($0)\" = ?)", arguments: [charlie])
                        ?? false
                }.map { "\(name).\($0)" }
            }
        }
        XCTAssertEqual(holding, [])
        replica.viewer = 1
        try await expect("SELECT COUNT(*) FROM account_card WHERE id = x'\(charlie.hexForTest)'", ["1"])
    }

    func testWritesGoThroughTheViewsAndKeepWhatTheyHide() async throws {
        replica.viewer = 2
        try await replica.write { db in
            try db.execute(sql: "UPDATE playlist SET name = 'Renamed' WHERE name = 'Charlie mix'")
            try db.execute(
                sql: "INSERT INTO favorite(account_id, item_id, created_at) VALUES (?, ?, 0)",
                arguments: [UID.n(2), UID.n(5)])
            try db.execute(sql: "UPDATE account_card SET color = 'teal' WHERE id = ?", arguments: [UID.n(1)])
        }
        replica.viewer = 1
        try await expect(
            "SELECT name, owner_id, created_by FROM playlist WHERE id = x'\(UID.n(50).hexForTest)'",
            ["Renamed 30 30"], "the hidden owner is kept")
        try await expect("SELECT account_id, item_id FROM favorite", ["2 5"])
        try await expect("SELECT color FROM account_card WHERE name = 'Avery'", ["teal"])
        try await replica.write { db in
            try db.execute(sql: "DELETE FROM friendship")
        }
        try await expect("SELECT COUNT(*) FROM friendship", ["0"])
    }

    func testSyncAppliesPeopleRowsAndTombstonesBehindTheViews() async throws {
        let synced = try fixture.open()
        try synced.adopt(
            SyncFixture.snapshot(
                in: fixture.downloads, version: 5,
                rows: """
                    INSERT INTO account VALUES (\(sqlID(1)), 'adult', 'Avery', 0, NULL);
                    INSERT INTO account_card VALUES (\(sqlID(30)), 'Charlie', 'adult', NULL);
                    INSERT INTO account_visible VALUES (\(sqlID(1)), \(sqlID(30)));
                    """), prepare: ReplicaSearch.build)
        replica = synced
        replica.viewer = 1
        try await expect("SELECT id, name FROM account_card", ["30 Charlie"])
        let transport = SyncTransport()
        transport.routes.respond = { sent in
            guard sent.path == "/sync/changes" else { return nil }
            return (
                .ok,
                SyncFixture.diff(
                    version: 8,
                    tables: [
                        .init(
                            "account_card", #"["id","name","kind"]"#,
                            #"[[\#(SyncFixture.id(40)),"Dee","adult"],[\#(SyncFixture.id(41)),"Eli","adult"]]"#),
                        .init(
                            "account_visible", #"["profile_id","account_id"]"#,
                            #"[[\#(SyncFixture.id(1)),\#(SyncFixture.id(40))]]"#),
                    ],
                    tombstones: [
                        ("account_card", "[[\(SyncFixture.id(30))]]"),
                        ("account_visible", "[[\(SyncFixture.id(1)),\(SyncFixture.id(30))]]"),
                    ])
            )
        }
        try await SyncEngine(
            replica: replica, endpoint: .default, token: "tok", transport: transport, flush: {}, signOut: {}
        ).catchUp()
        try await expect("SELECT id, name FROM account_card", ["40 Dee"], "Eli is held, but no one here sees him")
        try await expect("SELECT version FROM sync_state", ["8"])
    }

    func expect(
        _ sql: String, _ expected: [String], _ message: String = "", file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let actual = try await rows(sql)
        XCTAssertEqual(actual, expected, message, file: file, line: line)
    }
}

extension UID {
    /// The id's 16 bytes in hex, for an SQL blob literal.
    var hexForTest: String { description.replacing("-", with: "") }
}
