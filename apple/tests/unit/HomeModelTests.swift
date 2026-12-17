import Foundation
import GRDB
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Home is the server's rows: the last answer, kept on the device, shows at
/// once, under the replica's newer watch states, until the next answer
/// replaces it.
@MainActor
final class HomeModelTests: XCTestCase {
    var transport: RoutingTransport!
    var fixture: ReplicaFixture!
    let server = ServerEndpoint(userInput: "192.168.1.9")!
    let latch = Latch()

    override func setUp() async throws {
        transport = RoutingTransport()
        fixture = ReplicaFixture()
    }

    override func tearDown() async throws {
        latch.close()
        fixture.remove()
    }

    /// Avery an adult (1) and Kit a kid to PG (2); Dune (20), Arrival (21)
    /// and Heat (22), and the video 70 of Workbench Weekly (60).
    private func library(_ rows: (Database) throws -> Void = { _ in }) throws -> Replica {
        try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.account(2, "Kit", kind: "kid", movies: "PG")
            try db.item(20, "movie", "Dune", runtime: 155, rating: "PG")
            try db.item(21, "movie", "Arrival", runtime: 116, rating: "PG")
            try db.item(22, "movie", "Heat", runtime: 170, rating: "PG")
            try db.library(4, "youtube")
            try db.channel(60, "Workbench Weekly", audience: .adults)
            try db.video(70, "The dishwasher video", channel: 60, durationMs: 2_520_000)
            try rows(db)
        }
    }

    private func catalog(_ replica: Replica, _ profile: UID = 1) -> CatalogModel {
        CatalogModel(client: server.client(token: "t", transport: transport), replica: replica, profileId: profile)
    }

    private func at(_ instant: String) -> Date { ISO8601DateFormatter().date(from: instant)! }

    private func state(_ item: UID, position: Int64, changed: String) -> WatchState {
        WatchState(itemId: item, positionMs: position, watched: false, playCount: 0, changedAt: at(changed))
    }

    private func movie(_ id: UID, _ title: String, position: Int64? = nil) -> HomeEntry {
        HomeEntry(
            item: Fixtures.decode(Fixtures.item(id, "movie", title, rating: "PG")),
            watchState: position.map { state(id, position: $0, changed: "2026-02-01T00:00:00Z") })
    }

    private func video(position: Int64) -> HomeEntry {
        HomeEntry(video: Fixtures.decode(Fixtures.video(70, "The dishwasher video", position: position)))
    }

    private func answer(_ profile: UID, _ rows: [HomeRow]) throws {
        let body = try XCTUnwrap(String(bytes: DownloadStore.encoder.encode(Home(rows: rows)), encoding: .utf8))
        transport.routes["GET /profiles/\(profile)/home"] = (.ok, body)
    }

    private func rows(_ kind: HomeRowKind, _ entries: HomeEntry...) -> HomeRow {
        HomeRow(kind: kind, entries: entries)
    }

    private func titles(_ home: HomeModel) -> [[String]] {
        home.rows.map { row in row.entries.map { $0.item.map(Catalog.title) ?? $0.video?.title ?? "" } }
    }

    func testTheKeptAnswerShowsWhileTheServerCannotBeReached() async throws {
        let replica = try library()
        try answer(
            1,
            [rows(.continueWatching, movie(20, "Dune", position: 60_000)), rows(.recentlyAdded, movie(21, "Arrival"))])
        await HomeModel().load(catalog(replica), server: server)

        transport.failure = URLError(.notConnectedToInternet)
        let home = HomeModel()
        await home.load(catalog(replica), server: server)

        XCTAssertEqual(titles(home), [["Dune"], ["Arrival"]])
        XCTAssertEqual(home.rows.map(\.kind), [.continueWatching, .recentlyAdded])
        XCTAssertTrue(home.loaded)
        XCTAssertTrue(home.settled, "a server that cannot be reached does not hold the splash")
    }

    /// Kept rows may be stale, so drawing them alone does not settle Home.
    func testKeptRowsDoNotSettleHomeBeforeTheServerAnswers() async throws {
        let replica = try library()
        try answer(1, [rows(.recentlyAdded, movie(21, "Arrival"))])
        await HomeModel().load(catalog(replica), server: server)
        try answer(1, [rows(.recentlyAdded, movie(22, "Heat"))])
        transport.hold = { [latch] _ in await latch.wait() }

        let home = HomeModel()
        let load = Task { await home.load(catalog(replica), server: server) }
        try await until { !home.rows.isEmpty }
        XCTAssertEqual(titles(home), [["Arrival"]])
        XCTAssertFalse(home.settled, "the splash would lift on rows the server is about to replace")

        latch.open()
        _ = await load.value
        XCTAssertEqual(titles(home), [["Heat"]])
        XCTAssertTrue(home.settled)
    }

    func testKeptRowsSettleHomeWhenTheServerIsSlowToAnswer() async throws {
        let replica = try library()
        try answer(1, [rows(.recentlyAdded, movie(21, "Arrival"))])
        await HomeModel().load(catalog(replica), server: server)
        transport.hold = { [latch] _ in await latch.wait() }

        let home = HomeModel(patience: .milliseconds(100))
        let load = Task { await home.load(catalog(replica), server: server) }
        try await until { !home.rows.isEmpty }
        XCTAssertFalse(home.settled)
        try await until { home.settled }
        XCTAssertEqual(titles(home), [["Arrival"]])
        XCTAssertFalse(home.loaded)

        latch.open()
        _ = await load.value
    }

    /// A Home row setting changed here, offline too, shows on the kept
    /// rows at once; the server's next answer is drawn as it comes.
    func testKeptRowsFollowTheProfilesHomeRowsAtOnce() async throws {
        let replica = try library()
        try answer(
            1,
            [
                rows(.continueWatching, movie(20, "Dune", position: 60_000)), rows(.nextUp, movie(22, "Heat")),
                rows(.recentlyAdded, movie(21, "Arrival")),
            ])
        await HomeModel().load(catalog(replica), server: server)
        try await replica.seed { db in
            try db.execute(
                sql: "INSERT INTO home_row VALUES (?1, 'recently_added', 10, 1), (?1, 'next_up', 20, 0)",
                arguments: [UID.n(1)])
        }
        transport.failure = URLError(.notConnectedToInternet)
        let home = HomeModel()
        await home.load(catalog(replica), server: server)
        XCTAssertEqual(home.rows.map(\.kind), [.continueWatching, .recentlyAdded])

        try await replica.seed { try $0.execute(sql: "UPDATE home_row SET enabled = 1") }
        await home.load(catalog(replica), server: server)
        XCTAssertEqual(home.rows.map(\.kind), [.continueWatching, .recentlyAdded, .nextUp])
    }

    func testTheReplicasNewerWatchStateWinsOverTheKeptOne() async throws {
        let replica = try library()
        try answer(
            1,
            [
                rows(
                    .continueWatching, movie(20, "Dune", position: 600_000), movie(21, "Arrival", position: 5_000),
                    video(position: 0))
            ])
        await HomeModel().load(catalog(replica), server: server)
        // Marks made here offline: Dune's after the answer, Arrival's before it.
        let later = state(20, position: 1_200_000, changed: "2026-03-01T00:00:00Z")
        let earlier = state(21, position: 100, changed: "2026-01-01T00:00:00Z")
        try await replica.seed { db in
            try db.insert(later, for: 1)
            try db.insert(earlier, for: 1)
            try db.watch(70, for: 1, position: 90_000, played: "2026-03-01T00:00:00Z")
        }

        transport.failure = URLError(.notConnectedToInternet)
        let home = HomeModel()
        await home.load(catalog(replica), server: server)

        let entries = try XCTUnwrap(home.rows.first).entries
        XCTAssertEqual(entries.map { $0.watchState?.positionMs }, [1_200_000, 5_000, nil])
        XCTAssertEqual(entries.last?.video?.positionMs, 90_000)
        XCTAssertEqual(entries.last?.video?.lastPlayedAt, at("2026-03-01T00:00:00Z"))
    }

    func testAKeptEntryWhoseItemTheReplicaNoLongerHasIsLeftOut() async throws {
        let replica = try library()
        try answer(
            1, [rows(.nextUp, movie(99, "Gone")), rows(.recentlyAdded, movie(98, "Lost"), movie(21, "Arrival"))])
        let home = HomeModel()
        await home.load(catalog(replica), server: server)

        XCTAssertEqual(titles(home), [["Arrival"]], "a row left with nothing is left out too")
    }

    func testAFreshAnswerReplacesTheKeptOneAndTheScreen() async throws {
        let replica = try library()
        try answer(1, [rows(.recentlyAdded, movie(21, "Arrival"))])
        await HomeModel().load(catalog(replica), server: server)
        try answer(1, [rows(.continueWatching, movie(22, "Heat", position: 1_000))])
        let latch = latch
        transport.hold = { sent in if sent.path.hasSuffix("/home") { await latch.wait() } }

        let home = HomeModel()
        let loading = Task { await home.load(catalog(replica), server: server) }
        try await until { titles(home) == [["Arrival"]] }
        XCTAssertFalse(home.loaded, "the server has not answered")
        latch.open()
        await loading.value

        XCTAssertEqual(titles(home), [["Heat"]])
        transport.hold = nil
        transport.failure = URLError(.notConnectedToInternet)
        let next = HomeModel()
        await next.load(catalog(replica), server: server)
        XCTAssertEqual(titles(next), [["Heat"]], "the fresh answer is the one kept")
    }

    func testAFailedOrRefusedRequestLeavesTheKeptRows() async throws {
        let replica = try library()
        try answer(1, [rows(.recentlyAdded, movie(21, "Arrival"))])
        let home = HomeModel()
        await home.load(catalog(replica), server: server)

        for status in [HTTPResponse.Status.internalServerError, .forbidden] {
            transport.routes["GET /profiles/\(UID.n(1))/home"] = (status, Fixtures.error("nope"))
            await home.load(catalog(replica), server: server)
            XCTAssertEqual(titles(home), [["Arrival"]], "\(status)")
            XCTAssertTrue(home.loaded)
        }
    }

    func testWithNoKeptAnswerAndNoServerHomeIsEmpty() async throws {
        transport.failure = URLError(.notConnectedToInternet)
        let home = HomeModel()
        await home.load(catalog(try library()), server: server)
        XCTAssertEqual(home.rows, [])
        XCTAssertTrue(home.loaded)
    }

    /// Each row of the kinds asked for as the server has it now: replaced, added where the profile's order puts it,
    /// or gone; every other row stays.
    func testWatchRowsGoInPlaceOfThoseShown() {
        let order: [HomeRowKind] = [.continueWatching, .recentlyAdded, .nextUp, .onNow, .occasion, .newVideos]
        let shown = [
            rows(.continueWatching, movie(20, "Dune")), rows(.recentlyAdded, movie(21, "Arrival")),
            rows(.onNow, movie(22, "Heat")), rows(.occasion, movie(20, "Dune")),
        ]
        let fresh = [
            rows(.continueWatching, movie(22, "Heat")), rows(.recentlyAdded, movie(20, "Dune")),
            rows(.nextUp, movie(21, "Arrival")),
        ]
        let patched = HomeModel.patched(shown, with: fresh, kinds: HomeModel.watchRows, order: order)
        XCTAssertEqual(patched.map(\.kind), [.continueWatching, .recentlyAdded, .nextUp, .occasion])
        XCTAssertEqual(patched.map { $0.items.map(\.id) }, [[22], [21], [21], [20]], "a row not asked for stays")
        XCTAssertEqual(HomeModel.watchRows, [.continueWatching, .nextUp, .onNow])
    }

    /// After a full load, the watch rows alone are asked for and merged in,
    /// on the screen and in the kept answer.
    func testAWatchRowsReloadAsksOnlyForThemAndKeepsTheRest() async throws {
        let replica = try library()
        try answer(
            1,
            [
                rows(.continueWatching, movie(20, "Dune", position: 60_000)), rows(.nextUp, movie(22, "Heat")),
                rows(.recentlyAdded, movie(21, "Arrival")),
            ])
        let home = HomeModel()
        let day = at("2026-12-25T15:00:00Z")
        let loaded = await home.load(catalog(replica), server: server, now: day)
        XCTAssertTrue(loaded)
        try answer(1, [rows(.continueWatching, movie(22, "Heat", position: 1000))])

        let reloaded = await home.reloadWatchRows(catalog(replica), server: server, now: day)
        XCTAssertTrue(reloaded)

        XCTAssertEqual(
            transport.queries(.get, "/profiles/\(UID.n(1))/home").last,
            "date=\(OccasionsModel.day(day, in: .current))&rows=continue_watching&rows=next_up&rows=on_now")
        XCTAssertEqual(titles(home), [["Heat"], ["Arrival"]])
        transport.failure = URLError(.notConnectedToInternet)
        let next = HomeModel()
        await next.load(catalog(replica), server: server)
        XCTAssertEqual(titles(next), [["Heat"], ["Arrival"]], "the kept answer has the new watch rows")
        let offline = await next.reloadWatchRows(catalog(replica), server: server)
        XCTAssertFalse(offline)
        XCTAssertEqual(titles(next), [["Heat"], ["Arrival"]])
    }

    /// A watch change during a full load, as a scan's while the profile plays elsewhere, keeps that load's rows.
    func testAWatchChangeDuringAFullLoadStillShowsTheFullAnswer() async throws {
        let (replica, home) = (try library(), HomeModel())
        try answer(1, [rows(.recentlyAdded, movie(21, "Arrival"))])
        await home.load(catalog(replica), server: server)
        try answer(1, [rows(.continueWatching, movie(20, "Dune")), rows(.recentlyAdded, movie(22, "Heat"))])
        transport.hold = { [latch] _ in await latch.wait() }
        let full = Task { await home.load(catalog(replica), server: server) }
        try await until { transport.sent.count == 2 }
        let watch = Task { await home.reloadWatchRows(catalog(replica), server: server) }
        try await until { transport.sent.count == 3 }
        for _ in 0..<2 { latch.open() }
        _ = await (full.value, watch.value)
        XCTAssertEqual(titles(home), [["Dune"], ["Heat"]], "the scan’s new title shows")
    }

    /// What a watch change must name for Home to reload its watch rows at once.
    func testHomeShowsTheItemsAndVideosOfItsRows() async throws {
        let replica = try library()
        try answer(
            1,
            [
                rows(.continueWatching, movie(20, "Dune", position: 60_000), video(position: 5_000)),
                rows(.recentlyAdded, movie(22, "Heat")),
            ])
        let home = HomeModel()

        await home.load(catalog(replica), server: server)

        XCTAssertEqual(home.shown, [20, 70, 22])
    }

    func testTheDateAskedForIsTheDevicesCalendarDay() async throws {
        try answer(1, [])
        let eastern = TimeZone(identifier: "America/New_York")!
        await HomeModel().load(
            catalog(try library()), server: server, now: at("2026-12-25T03:00:00Z"), timeZone: eastern)
        XCTAssertEqual(transport.queries(.get, "/profiles/\(UID.n(1))/home"), ["date=2026-12-24"])
    }

    func testASwitchedProfileShowsOnlyItsOwnKeptAnswer() async throws {
        let replica = try library()
        try answer(1, [rows(.recentlyAdded, movie(21, "Arrival"))])
        let home = HomeModel()
        await home.load(catalog(replica), server: server)

        transport.failure = URLError(.notConnectedToInternet)
        await home.load(catalog(replica, 2), server: server)
        XCTAssertEqual(home.rows, [], "the kid has no answer kept")
        await home.load(catalog(replica), server: server)
        XCTAssertEqual(titles(home), [["Arrival"]])
    }

    func testAnAdultsAnswerLandingAfterASwitchToAKidIsNeitherShownNorKeptAsTheKids() async throws {
        let replica = try library()
        try answer(1, [rows(.recentlyAdded, movie(22, "Heat"))])
        try answer(2, [rows(.recentlyAdded, movie(21, "Arrival"))])
        let latch = latch
        let adult = "/profiles/\(UID.n(1))/home"
        transport.hold = { sent in if sent.path == adult { await latch.wait() } }

        let home = HomeModel()
        let adultLoad = Task { await home.load(catalog(replica), server: server) }
        try await until { transport.paths(.get).contains(adult) }
        await home.load(catalog(replica, 2), server: server)
        latch.open()
        await adultLoad.value

        XCTAssertEqual(titles(home), [["Arrival"]])
        transport.hold = nil
        transport.failure = URLError(.notConnectedToInternet)
        let kid = HomeModel()
        await kid.load(catalog(replica, 2), server: server)
        XCTAssertEqual(titles(kid), [["Arrival"]])
        let avery = HomeModel()
        await avery.load(catalog(replica), server: server)
        XCTAssertEqual(titles(avery), [["Heat"]], "kept as the adult’s own")
    }
}

/// The kept answers go with the other values kept for the account.
@MainActor
final class HomeSignOutTests: XCTestCase {
    func testSigningOutDropsTheKeptAnswers() async throws {
        let transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
            "POST /me/lock": (.noContent, ""),
            "POST /profiles/\(UID.n(1))/unlock": (.noContent, ""),
            "GET /profiles/\(UID.n(1))/home": (.ok, #"{"rows":[]}"#),
        ])
        let model = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport,
            replicaDirectory: Fixtures.replicas)
        try await model.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        let server = try XCTUnwrap(model.endpoint)
        let sync = try XCTUnwrap(model.sync)
        let catalog = CatalogModel(
            client: try XCTUnwrap(model.client), replica: sync.replica, queue: sync.queue, profileId: 1)
        await HomeModel().load(catalog, server: server)
        let key = AppModel.keptHome(server, 1)
        XCTAssertNotNil(Replica(directory: model.replicaDirectory).kept(key))

        await model.signOut()

        XCTAssertNil(Replica(directory: model.replicaDirectory).kept(key))
    }
}
