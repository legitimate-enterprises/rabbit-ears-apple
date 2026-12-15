import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A row's key as the replica stores it, its ids as uid.N.
func key(_ parts: UID...) -> Replica.Key { parts.map(\.databaseValue) }

/// What a commit to these rows reports, by table.
func rows(_ group: Replica.Group, _ tables: [String: Set<Replica.Key>]) -> Replica.Change {
    .init(group: group, scope: .rows(tables))
}

/// A write's report of these rows.
func reported(_ named: (String, Replica.Key)...) -> Replica.Changes {
    var changes = Replica.Changes()
    for (table, key) in named { changes.insert(key, in: table) }
    return changes
}

extension Replica {
    /// Every change emitted before now, in order, read from `changes` up to a marker this writes.
    func emitted(_ changes: inout AsyncStream<Change>.Iterator) async throws -> [Change] {
        let marker = reported(("favorite", ["marker".databaseValue]))
        try await write { _ in ((), marker) }
        var seen: [Change] = []
        while let change = await changes.next() {
            if change == rows(.favorites, ["favorite": [["marker".databaseValue]]]) { return seen }
            seen.append(change)
        }
        return seen
    }
}

/// Every write path reports what it changed once it commits: a sync page
/// the rows it changed, an action the rows it touched, and a new replica,
/// a change of profile or people moved at open everything.
@MainActor
final class ReplicaChangesTests: XCTestCase {
    var fixture: ReplicaFixture!
    var transport: SyncTransport!

    override func setUp() {
        fixture = ReplicaFixture()
        transport = SyncTransport()
    }

    override func tearDown() { fixture.remove() }

    private func engine(_ replica: Replica, flush: @escaping @Sendable () async throws -> Void = {}) -> SyncEngine {
        SyncEngine(
            replica: replica, endpoint: .default, token: "tok", transport: transport, flush: flush, signOut: {})
    }

    private func page(_ answer: String) {
        transport.routes.respond = { $0.path == "/sync/changes" ? (.ok, answer) : nil }
    }

    /// A replica at version 5 of Antenna (1) and Bunny (2), Avery (1) partway through both.
    private func synced() throws -> Replica {
        let replica = try fixture.open()
        try replica.adopt(
            SyncFixture.snapshot(
                in: fixture.downloads, version: 5, titles: ["Antenna", "Bunny"],
                rows: """
                    INSERT INTO watch_state VALUES (\(sqlID(1)), \(sqlID(1)), 0, 0, 1700000000000),
                        (\(sqlID(1)), \(sqlID(2)), 9, 0, 1700000000000);
                    """), prepare: ReplicaSearch.build)
        return replica
    }

    func testAPageReportsExactlyTheRowsItChangedByWholeKeyItsDeletionsAmongThem() async throws {
        let replica = try synced()
        var changes = replica.changes.makeAsyncIterator()
        _ = try await replica.emitted(&changes)
        let id = SyncFixture.id
        page(
            SyncFixture.diff(
                version: 8,
                tables: [
                    .init(
                        "item", #"["id","kind","parsed_title"]"#,
                        #"[[\#(id(1)),"movie","Antenna"],[\#(id(3)),"movie","Dish"]]"#),
                    .init(
                        "watch_state", #"["account_id","item_id","position_ms","watched","changed_at"]"#,
                        #"[[\#(id(1)),\#(id(1)),0,0,1700000000000],[\#(id(1)),\#(id(2)),500,1,1800000000000]]"#),
                ],
                tombstones: [("watch_state", "[[\(id(1)),\(id(1))]]"), ("item", "[[\(id(9))]]")]))

        try await engine(replica).catchUp()

        let emitted = try await replica.emitted(&changes)
        XCTAssertEqual(
            emitted,
            [
                rows(.library, ["item": [key(3)]]),
                rows(.watched, ["watch_state": [key(1, 2), key(1, 1)]]),
            ], "the identical rows and the tombstone of a row not held change nothing")
    }

    func testAPageOfRowsAsTheyAreStoredReportsNothingAndStillMovesTheVersion() async throws {
        let replica = try synced()
        var changes = replica.changes.makeAsyncIterator()
        _ = try await replica.emitted(&changes)
        page(
            SyncFixture.diff(
                version: 8,
                tables: [
                    .init(
                        "watch_state", #"["account_id","item_id","position_ms","watched","changed_at"]"#,
                        #"[[\#(SyncFixture.id(1)),\#(SyncFixture.id(2)),9,0,1700000000000]]"#)
                ]))

        try await engine(replica).catchUp()

        let emitted = try await replica.emitted(&changes)
        XCTAssertEqual(emitted, [])
        let version = try await replica.read { try Int64.fetchOne($0, sql: "SELECT version FROM sync_state") }
        XCTAssertEqual(version, 8)
    }

    func testAPageDeferredForUnsentActionsReportsNothingUntilItIsApplied() async throws {
        let replica = try synced()
        try await replica.seed { try $0.execute(sql: ReplicaFixture.enqueue("a")) }
        var changes = replica.changes.makeAsyncIterator()
        _ = try await replica.emitted(&changes)
        page(
            SyncFixture.diff(
                version: 8,
                tables: [
                    .init("item", #"["id","kind","parsed_title"]"#, #"[[\#(SyncFixture.id(3)),"movie","Dish"]]"#)
                ]))
        let flushes = Log<Void>()

        try await engine(replica) {
            flushes.add(())
            if flushes.all.count == 2 {
                try await replica.write { db in
                    try db.execute(sql: "DELETE FROM queue.action")
                    return ((), .none)
                }
            }
        }.catchUp()

        XCTAssertEqual(flushes.all.count, 2, "the first page was deferred")
        let emitted = try await replica.emitted(&changes)
        XCTAssertEqual(emitted, [rows(.library, ["item": [key(3)]])], "once, for the page applied")
    }

    func testAWriteRolledBackReportsNothing() async throws {
        let replica = try synced()
        var changes = replica.changes.makeAsyncIterator()
        _ = try await replica.emitted(&changes)
        struct Undone: Error {}

        _ = try? await replica.write { db -> ((), Replica.Changes) in
            var changed = Replica.Changes()
            changed.insert(key(1, 1), in: "watch_state")
            try db.execute(sql: "DELETE FROM watch_state")
            throw Undone()
        }

        let emitted = try await replica.emitted(&changes)
        XCTAssertEqual(emitted, [])
    }

    func testANewReplicaAndAnotherProfileShownReportEverythingAndTimeAloneItsGroup() async throws {
        let replica = try fixture.open()
        var changes = replica.changes.makeAsyncIterator()
        let everything = Replica.Group.allCases.map { Replica.Change(group: $0, scope: .all) }

        try replica.adopt(fixture.snapshot(version: 5))
        let adopted = try await replica.emitted(&changes)
        XCTAssertEqual(adopted, everything)

        replica.viewer = 1
        replica.viewer = 1
        let shown = try await replica.emitted(&changes)
        XCTAssertEqual(shown, everything, "once, for the one change of profile")

        replica.elapsed(.stations)
        let elapsed = try await replica.emitted(&changes)
        XCTAssertEqual(elapsed, [.init(group: .stations, scope: .all)])
    }

    func testOpeningAReplicaWhosePeopleMoveReportsEverythingAndOneAlreadyMovedNothing() async throws {
        try fixture.open().adopt(fixture.snapshot(version: 5))
        let name = "replica-9-\(UUID().uuidString).sqlite"
        try FileManager.default.moveItem(
            at: fixture.snapshot(version: 9), to: fixture.directory.appending(path: name))
        try Data(name.utf8).write(to: fixture.pointer, options: .atomic)

        let moved = try fixture.open()
        var changes = moved.changes.makeAsyncIterator()
        let emitted = try await moved.emitted(&changes)
        XCTAssertEqual(emitted, Replica.Group.allCases.map { .init(group: $0, scope: .all) })
        moved.close()

        let again = try fixture.open()
        var more = again.changes.makeAsyncIterator()
        let none = try await again.emitted(&more)
        XCTAssertEqual(none, [])
    }
}

/// An action reports the rows it touches, keyed as a page keys them; the
/// queue's own writes report nothing.
final class ActionChangesTests: ActionQueueCase {
    private func library() throws -> Replica {
        try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.item(20, "movie", "Dune", rating: "PG-13")
            try db.item(10, "show", "Alpha", rating: "TV-PG")
            try db.item(11, "season", "Season 1", parent: 10, season: 1, rating: "TV-PG")
            try db.item(12, "episode", "Pilot", parent: 11, season: 1, episode: 1, rating: "TV-PG")
            try db.item(13, "episode", "Second", parent: 11, season: 1, episode: 2, rating: "TV-PG")
        }
    }

    func testAnActionReportsTheRowsItTouchesKeyedAsAPageKeysThem() async throws {
        let replica = try library()
        let queue = queue(replica)
        var changes = replica.changes.makeAsyncIterator()
        _ = try await replica.emitted(&changes)

        try await queue.putWatchState(false, positionMs: 60_000, item: 20, as: 1)
        try await queue.putWatchStates(true, items: [10], as: 1, in: replica)
        try await queue.moveProgress(.collection(5), to: 0, itemId: 20, as: 1)

        let emitted = try await replica.emitted(&changes)
        XCTAssertEqual(
            emitted,
            [
                rows(.watched, ["watch_state": [key(1, 20)]]),
                rows(.watched, ["watch_state": [key(1, 12), key(1, 13)]]),
                rows(.watched, ["collection_progress": [key(1, 5)]]),
            ])
    }

    func testAnActionTouchingNoRowAndTheQueuesOwnWritesReportNothing() async throws {
        let replica = try library()
        let queue = queue(replica)
        var changes = replica.changes.makeAsyncIterator()
        _ = try await replica.emitted(&changes)

        try await queue.reportClientErrors([], as: 1)
        let flushed = await queue.flush()
        XCTAssertEqual(flushed, .done)

        let emitted = try await replica.emitted(&changes)
        XCTAssertEqual(emitted, [])
    }
}
