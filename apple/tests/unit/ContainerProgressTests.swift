import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A profile's place in a playlist or collection: its Play button, Home's line, the marker, and its moves.
@MainActor
final class ContainerProgressTests: XCTestCase {
    private func place(_ status: ContainerPlace.Status, _ index: Int, of count: Int) -> ContainerPlace {
        ContainerPlace(status: status, index: index, count: count, itemId: nil)
    }

    func testTheServersProgressReadsAsAPlace() throws {
        let json = #"""
            {"playlistId":"\#(UID.n(3))","status":"resuming","itemId":"\#(UID.n(21))","index":3,"count":27,
            "startedAt":"2026-12-01T00:00:00Z","changedAt":"2026-12-02T00:00:00Z"}
            """#
        let progress = try XCTUnwrap(ContainerPlace(Fixtures.decode(json, as: PlaylistProgress.self)))
        XCTAssertEqual(progress, ContainerPlace(status: .resuming, index: 3, count: 27, itemId: 21))
        let rewinding = json.replacingOccurrences(of: "resuming", with: "rewinding")
        XCTAssertNil(ContainerPlace(Fixtures.decode(rewinding, as: PlaylistProgress.self)), "a status it does not know")
        XCTAssertEqual(progress.line(in: "MCU Chronological"), "4 of 27 in MCU Chronological")
        XCTAssertEqual(progress.current, 3)
    }

    func testACompletePlaceMarksNoRowAndDoesNotResume() {
        let complete = place(.complete, 27, of: 27)
        XCTAssertFalse(complete.resumes)
        XCTAssertNil(complete.current)
        XCTAssertTrue(place(.next, 4, of: 27).resumes, "a next item still resumes the container")
    }

    func testPlayReadsResumeOnlyWhileThePlaceIsUnfinished() {
        let titles = ["Captain America", "Agent Carter", "Eternals", "Captain Marvel"]
        let resuming = ContainerPlay(place: place(.resuming, 3, of: 4), titles: titles)
        XCTAssertEqual([resuming.label, resuming.span], ["Resume", "4 of 4 · Captain Marvel"])
        XCTAssertEqual(resuming.index, 3)
        for none in [nil, place(.complete, 4, of: 4)] {
            let play = ContainerPlay(place: none, titles: titles)
            XCTAssertEqual([play.label, play.span], ["Play", "1 of 4 · Captain America"])
            XCTAssertEqual(play.index, 0)
        }
        XCTAssertNil(ContainerPlay(place: nil, titles: []).span)
    }

    func testAShowPlaysItsResumeTargetAndResumesWhilePartlyWatched() {
        let catalog = Catalog(
            items: [
                Fixtures.item(1, "show", "The Expanse"), Fixtures.item(2, "season", "Season 4", parent: 1, season: 4),
                Fixtures.item(3, "episode", "Displacement", parent: 2, season: 4, episode: 6),
                Fixtures.item(4, "episode", "The One-Eyed Man", parent: 2, season: 4, episode: 7),
            ].map { Fixtures.decode($0, as: Item.self) },
            watch: [Fixtures.decode(Fixtures.watch(3, watched: true), as: WatchState.self)])
        let play = catalog.containerPlay(1)
        XCTAssertEqual(play?.label, "Resume")
        XCTAssertEqual(play?.span, "S4 E7 · The One-Eyed Man")
        let unwatched = Catalog(items: catalog.items.values.map { $0 })
        XCTAssertEqual(unwatched.containerPlay(1)?.label, "Play")
    }

    func testHomeNamesTheContainerATitlePlaysIn() {
        let json = #"""
            {"item":\#(Fixtures.item(21, "movie", "Captain Marvel")),
            "playlist":\#(Fixtures.playlist(3, "MCU Chronological", kind: "movies", count: 27)),
            "playlistProgress":{"playlistId":"\#(UID.n(3))","status":"resuming","itemId":"\#(UID.n(21))",
            "index":3,"count":27,"startedAt":"2026-12-01T00:00:00Z","changedAt":"2026-12-02T00:00:00Z"}}
            """#
        XCTAssertEqual(
            Fixtures.decode(json, as: HomeEntry.self).containerLine, "4 of 27 in MCU Chronological")
        XCTAssertNil(
            Fixtures.decode(#"{"item":\#(Fixtures.item(21, "movie", "Dune"))}"#, as: HomeEntry.self).containerLine)
    }

    /// Avery (1) is 30 s into Comet (22); the play order is Dune (20), Comet (22), Arrival (24).
    private func stored(_ sql: String? = nil, items: [UID] = [20, 22, 24]) async throws -> ContainerPlace? {
        let fixture = ReplicaFixture()
        defer { fixture.remove() }
        let replica = try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.watch(22, for: 1, position: 30_000)
            if let sql { try db.execute(sql: sql) }
        }
        return try await replica.read { db in
            try CatalogModel.storedPlace(db, 1, .playlist(3), items: items)
        }
    }

    private func anchor(seq: Int, item: Int?) -> String {
        "INSERT INTO playlist_progress(account_id, playlist_id, item_id, seq, started_at, changed_at) "
            + "VALUES (\(sqlID(1)), \(sqlID(3)), \(item.map(sqlID) ?? "NULL"), \(seq), 0, 0)"
    }

    func testOfflineTheStoredAnchorIsTheCurrentRow() async throws {
        let none = try await stored()
        XCTAssertNil(none)
        let resuming = try await stored(anchor(seq: 1, item: 22))
        XCTAssertEqual(resuming, ContainerPlace(status: .resuming, index: 1, count: 3, itemId: 22))
        let next = try await stored(anchor(seq: 2, item: 24))
        XCTAssertEqual(next, ContainerPlace(status: .next, index: 2, count: 3, itemId: 24))
    }

    func testOfflineAnAnchorThatMovedFollowsItsItemAndOneGoneKeepsItsIndex() async throws {
        let moved = try await stored(anchor(seq: 0, item: 22))
        XCTAssertEqual(moved?.index, 1, "its item’s first row")
        let gone = try await stored(anchor(seq: 2, item: nil))
        XCTAssertEqual(gone?.itemId, 24, "the rows from its index")
        let past = try await stored(anchor(seq: 3, item: nil))
        XCTAssertEqual(past, ContainerPlace(status: .complete, index: 3, count: 3, itemId: nil))
    }

    func testStartOverSkipAndClearMoveTheAnchorHereAndQueueTheServersCalls() async throws {
        let synced = try SyncedReplica { db in try db.account(1, "Avery") }
        defer { synced.remove() }
        try await synced.queue.moveProgress(.playlist(3), to: 0, itemId: 20, restart: true, as: 1)
        XCTAssertEqual(
            try synced.queued(), ["putPlaylistProgress PUT /profiles/\(UID.n(1))/playlists/\(UID.n(3))/progress"])
        XCTAssertEqual(try synced.lastBody()?["restart"] as? Bool, true)
        XCTAssertEqual(try synced.lastTouched(), ["playlist_progress \(UID.n(1)) \(UID.n(3))"])
        let seqs: [Int64] = try await synced.read("SELECT seq FROM playlist_progress")
        XCTAssertEqual(seqs, [0])

        try await synced.queue.moveProgress(.playlist(3), to: 0, itemId: 20, skip: true, landing: (1, 22), as: 1)
        XCTAssertEqual(try synced.lastBody()?["skip"] as? Bool, true)
        XCTAssertEqual(try synced.lastBody()?["index"] as? Int, 0, "the server moves past the row it is sent")
        let skipped: [Int64] = try await synced.read("SELECT seq FROM playlist_progress")
        let item: [UID] = try await synced.read("SELECT item_id FROM playlist_progress")
        XCTAssertEqual(skipped, [1])
        XCTAssertEqual(item, [22])

        try await synced.queue.clearProgress(.collection(5), as: 1)
        XCTAssertEqual(
            try synced.queued().last?.hasPrefix(
                "deleteCollectionProgress DELETE /profiles/\(UID.n(1))/collections/\(UID.n(5))/progress?at="), true)
        try await synced.queue.clearProgress(.playlist(3), as: 1)
        let left: [Int64] = try await synced.read("SELECT COUNT(*) FROM playlist_progress")
        XCTAssertEqual(left, [0])
    }

    func testAMoveOverAnAnchorThatChangedLaterIsDropped() async throws {
        let synced = try SyncedReplica { db in
            try db.account(1, "Avery")
            try db.execute(
                sql: "INSERT INTO collection_progress(account_id, collection_id, item_id, seq, started_at, changed_at) "
                    + "VALUES (\(sqlID(1)), \(sqlID(5)), \(sqlID(24)), 2, 0, \(Int64.max))")
        }
        defer { synced.remove() }
        try await synced.queue.moveProgress(.collection(5), to: 0, itemId: 20, as: 1)
        let seqs: [Int64] = try await synced.read("SELECT seq FROM collection_progress")
        XCTAssertEqual(seqs, [2])
    }

    func testAPlaylistQueueStartsEachRowAtItsIndexAndACollectionOrShuffleSendsNone() throws {
        let rows = [20, 22, 24].map { id in
            Fixtures.decode(Fixtures.row(entry: id, item: id, kind: "movie"), as: PlayOrderRow.self)
        }
        let playlist = try XCTUnwrap(VideoQueue(rows, start: 1, playlistId: 3, name: "Marathon"))
        XCTAssertEqual(playlist.playIndex, 1)
        XCTAssertEqual(playlist.next?.playIndex, 2)
        XCTAssertEqual(playlist.next?.line, "3 of 3 in Marathon")
        XCTAssertFalse(playlist.isShuffle)
        let movies = rows.compactMap(\.item)
        let collection = try XCTUnwrap(VideoQueue(collection: 5, name: "Comet saga", movies: movies, start: 0))
        XCTAssertEqual([collection.playIndex, collection.next?.collectionId.map { _ in 1 }], [nil, 1])
        XCTAssertFalse(collection.isShuffle)
        XCTAssertEqual(collection.line, "1 of 3 in Comet saga")
        let shuffle = try XCTUnwrap(VideoQueue(shuffling: movies, order: { $0 }))
        XCTAssertEqual([shuffle.playIndex], [nil])
        XCTAssertNil(shuffle.line)
    }

    func testAVideoRowPlaysAsItsItem() throws {
        let video =
            #"{"entryId":"\#(UID.n(9))","itemId":"\#(UID.n(70))","kind":"video","#
            + #""video":\#(Fixtures.video(70, "Gears"))}"#
        let queue = try XCTUnwrap(VideoQueue([Fixtures.decode(video, as: PlayOrderRow.self)], start: 0, playlistId: 3))
        XCTAssertEqual(queue.current.id, 70)
        XCTAssertEqual(Catalog.title(queue.current), "Gears")
    }
}

@MainActor
final class ContainerStartTests: XCTestCase {
    func testARowOfAPlaylistSendsItsIndexAndAMovieOfACollectionItsCollection() async throws {
        let server = ServerEndpoint(userInput: "192.168.1.9")!
        let transport = RoutingTransport([
            "POST /playback/sessions": (.created, Fixtures.stream()),
            "POST /capabilities": (.created, "{}"),
        ])
        let item = Fixtures.decode(Fixtures.item(21, "movie", "Captain Marvel"), as: Item.self)
        for (playlist, index, collection) in [(UID?.some(3), Int?.some(4), UID?.none), (nil, nil, UID?.some(5))] {
            let player = PlayerModel(
                client: server.client(token: "t", transport: transport), endpoint: server, profileId: 2, item: item,
                output: FakeOutput(), capabilities: FakeCapabilities(), playlistId: playlist, index: index,
                collectionId: collection)
            await player.start(positionMs: 0)
            let body = try XCTUnwrap(transport.json(.post, "/playback/sessions"))
            XCTAssertEqual(body["index"] as? Int, index)
            XCTAssertEqual(body["collectionId"] as? String, collection?.description)
            XCTAssertEqual(body["playlistId"] as? String, playlist?.description)
        }
    }
}
