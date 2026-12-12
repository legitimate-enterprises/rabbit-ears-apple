import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// SyncEndToEndTests of the action queue, a restart and a revoked device.
extension SyncEndToEndTests {
    // MARK: 4. The offline queue

    func testActionsQueuedOfflineShowAtOnceAndReachTheServerInOrder() async throws {
        let device = try device()
        let (adult, rest) = (server.adult, server.adult.rest)
        let (watched, played) = (try server.movie("After the Rain"), try server.movie("Golden Hour"))
        let show = try server.item("The Guild", .show)
        let playlist = try await queuedPlaylist()
        let playsBefore = try await Served.watchState(rest, adult.id, played)?.playCount ?? 0
        try await device.engine.catchUp()

        let queue = device.queue
        let playlists = PlaylistsModel(
            client: rest, replica: device.replica, queue: queue, profileId: adult.id)
        try await queue.putWatchState(true, item: watched, as: adult.id)
        try await queue.putWatchStates(true, items: [show], as: adult.id, in: device.replica)
        try await queue.setProfilePreferences(adult.id, color: nil, hideKidsContent: nil, autoplay: false, as: adult.id)
        let read = await playlists.entries(of: playlist)
        let entries = try XCTUnwrap(read)
        await playlists.move(entries[3], to: 1)
        await playlists.remove(entries[0])
        try await queue.recordPlay(item: played, edition: nil, as: adult.id, at: Date())
        XCTAssertNil(playlists.error)

        let episodes = try await assertShownAtOnce(device, watched: watched, show: show)
        let order = await playlists.entries(of: playlist)?.map(\.itemId)
        XCTAssertEqual(order, [entries[3], entries[1], entries[2]].map(\.itemId), "the playlist changed at once")
        let unsent = try await device.queued()
        XCTAssertEqual(unsent, 6, "nothing sent")

        let started = ContinuousClock.now
        let flushed = await queue.flush()
        XCTAssertEqual(flushed, .done)
        print("sync-e2e: 6 queued actions flushed in \(ContinuousClock.now - started)")
        try await device.engine.catchUp()

        let served = try await rest.listPlaylistEntries(path: .init(profileId: adult.id, playlistId: playlist))
            .ok.body.json.items
        Parity.list(await playlists.entries(of: playlist) ?? [], served, "the queued playlist")
        XCTAssertEqual(served.map(\.itemId), order, "the server's order is the queue's")
        try await assertWatchStates(device, watched: [watched] + episodes)
        let playsAfter = try await Served.watchState(rest, adult.id, played)?.playCount
        XCTAssertEqual(playsAfter, playsBefore + 1, "one play")
        let me = try await rest.getProfile(path: .init(profileId: adult.id)).ok.body.json
        XCTAssertEqual(me.autoplay, false)
        let left = try await device.queued()
        XCTAssertEqual(left, 0)
        _ = try await rest.setProfilePreferences(path: .init(profileId: adult.id), body: .json(.init(autoplay: true)))
            .ok
    }

    /// The replica shows the watched movie and the show's episodes watched
    /// and autoplay off; answers the episodes.
    private func assertShownAtOnce(_ device: SyncDevice, watched: UID, show: UID) async throws -> [UID] {
        let adult = server.adult.id
        let episodes = try await device.replica.read { db in
            try UID.fetchAll(
                db, sql: "SELECT e.id FROM item e JOIN item s ON s.id = e.parent_id WHERE s.parent_id = ?",
                arguments: [show])
        }
        XCTAssertFalse(episodes.isEmpty)
        let local = try await device.replica.read { db in
            (
                try Bool.fetchAll(
                    db,
                    sql: "SELECT watched FROM watch_state WHERE account_id = ? "
                        + "AND item_id IN (SELECT unhex(value, '-') FROM json_each(?))",
                    arguments: [adult, ReplicaRows.json([watched] + episodes)]),
                try Bool.fetchOne(db, sql: "SELECT no_autoplay FROM account WHERE id = ?", arguments: [adult])
            )
        }
        XCTAssertEqual(local.0, Array(repeating: true, count: episodes.count + 1), "watched at once")
        XCTAssertEqual(local.1, true, "autoplay off at once")
        return episodes
    }

    /// A playlist of four movies, made online.
    private func queuedPlaylist() async throws -> UID {
        let (adult, rest) = (server.adult.id, server.adult.rest)
        let playlist = try await rest.createPlaylist(
            path: .init(profileId: adult), body: .json(.init(name: "Queued", kind: .movies))
        ).created.body.json
        for title in ["Aurora", "Blue Horizon", "Wildflower", "The Long Way Home"] {
            _ = try await rest.addPlaylistEntry(
                path: .init(profileId: adult, playlistId: playlist.id),
                body: .json(.init(itemId: try server.movie(title)))
            ).created
        }
        return playlist.id
    }

    /// The adult's watch states read are the server's, `watched` among them watched.
    private func assertWatchStates(_ device: SyncDevice, watched: [UID]) async throws {
        let adult = server.adult
        let states = try await Served.watchStates(adult.rest, adult.id)
        let mine = try await device.replica.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM watch_state WHERE account_id = ?", arguments: [adult.id])
                .map(ReplicaRows.watchState)
        }
        Parity.list(mine.sorted { $0.itemId < $1.itemId }, states.sorted { $0.itemId < $1.itemId }, "watch states")
        for id in watched { XCTAssertEqual(states.first { $0.itemId == id }?.watched, true) }
    }

    // MARK: 4a. Creates queued offline

    /// A playlist with entries, and a station made and then
    /// replaced, all while the models reach no server: each shows at once
    /// under the id made here, and the server keeps every id it is sent.
    func testCreatesQueuedOfflineKeepTheIdsMadeOnTheDevice() async throws {
        let device = try device()
        try await device.engine.catchUp()
        let (adult, rest) = (server.adult, server.adult.rest)
        let offline = try Client.connect(to: XCTUnwrap(URL(string: "http://127.0.0.1:1")), token: nil)
        let (replica, queue, engine) = (device.replica, device.queue, device.engine)
        let playlists = PlaylistsModel(
            client: offline, replica: replica, queue: queue, profileId: adult.id)
        let stations = StationsModel(client: offline, replica: replica, queue: queue, profileId: adult.id)

        let made = await playlists.create(name: "Made offline", kind: .movies)
        let playlist = try XCTUnwrap(made, "createPlaylist")
        let titles = [try server.movie("Aurora"), try server.movie("Golden Hour")]
        let added = await playlists.add(titles, to: playlist.id)
        XCTAssertTrue(added, "addPlaylistEntries")
        let read = await playlists.entries(of: playlist.id)
        let entries = try XCTUnwrap(read)
        XCTAssertEqual(entries.map(\.itemId), titles)
        var form = StationForm(kind: .movies)
        (form.name, form.schedule, form.days) = ("Offline evenings", .chosen, [.monday, .friday])
        form.times = [.init(from: "18:00", to: "20:00")]
        let first = await stations.save(form)
        let station = try XCTUnwrap(first, "createStation")
        form = StationForm(station)
        form.name = "Offline late evenings"
        form.times = station.times + [.init(from: "21:00", to: "23:00")]
        let second = await stations.save(form, as: station.id)
        let replaced = try XCTUnwrap(second, "replaceStation")
        XCTAssertNil(playlists.error)
        XCTAssertEqual(replaced.id, station.id)
        XCTAssertEqual(replaced.playlistId, station.playlistId, "the station keeps its own playlist")
        XCTAssertEqual(replaced.times.first?.id, station.times.first?.id, "an unchanged range keeps its id")
        let times = replaced.times.compactMap(\.id)
        XCTAssertEqual(Set(times).count, 2, "every range has an id of its own")
        let unsent = try await device.queued()
        XCTAssertEqual(unsent, 4, "nothing sent")

        let flushed = await queue.flush()
        XCTAssertEqual(flushed, .done)
        XCTAssertEqual(device.notices.all, [], "the server took every create")
        try await engine.catchUp()

        let servedPlaylist = try await rest.getPlaylist(path: .init(profileId: adult.id, playlistId: playlist.id))
            .ok.body.json
        await playlists.load()
        Parity.value(playlists.playlists.first { $0.id == playlist.id }, Optional(servedPlaylist), "the playlist")
        let servedEntries = try await rest.listPlaylistEntries(
            path: .init(profileId: adult.id, playlistId: playlist.id)
        ).ok.body.json.items
        XCTAssertEqual(servedEntries.map(\.id), entries.map(\.id), "the entries' ids")
        Parity.list(await playlists.entries(of: playlist.id) ?? [], servedEntries, "the entries")
        try await assertStationServed(station, times: times, in: stations)
        let left = try await device.queued()
        XCTAssertEqual(left, 0)
    }

    /// The replaced station the server serves is the one read here, under the ids made on the device.
    private func assertStationServed(_ station: Station, times: [UID], in stations: StationsModel) async throws {
        var servedStation = try await server.adult.rest.getStationV3(path: .init(stationId: station.id)).ok.body.json
        XCTAssertEqual(servedStation.name, "Offline late evenings")
        XCTAssertEqual(servedStation.playlistId, station.playlistId, "the own playlist's id")
        XCTAssertEqual(servedStation.times.compactMap(\.id), times, "the ranges' ids")
        let listed = await stations.list()
        var readStation = try XCTUnwrap(listed?.first { $0.id == station.id })
        // The live position is each answer's own instant's.
        (readStation.onAir.positionMs, servedStation.onAir.positionMs) = (nil, nil)
        Parity.value(readStation, servedStation, "the station")
    }

    // MARK: 5. A rejection heals

    func testAProfileOfferQueuedOfflineReachesTheServerUnderItsIdAndIsWithdrawn() async throws {
        let device = try device()
        try await device.engine.catchUp()
        let (adult, sam, queue) = (server.adult, try server.profile("Sam"), device.queue)
        device.replica.viewer = adult.id
        let offers = { try await device.replica.read { try FriendLists.read($0, for: adult.id, at: Date()) } }
        let id = UID.new()
        try await queue.sendProfileOffer(id, of: sam.id, to: "queued@example.com", as: adult.id)
        let shown = try await offers().offersSent.first { $0.id == id }
        XCTAssertEqual(shown?.profileName, "Sam", "shown at once")

        var flushed = await queue.flush()
        XCTAssertEqual(flushed, .done)
        try await device.engine.catchUp()
        var served = try await adult.rest.listProfileOffers().ok.body.json.outgoing
        XCTAssertEqual(served.first { $0.id == id }?.email, "queued@example.com", "under the id made here")
        Parity.list(try await offers().offersSent.map(\.id), served.map(\.id), "offers sent")

        try await queue.withdrawProfileOffer(id, as: adult.id)
        let left = try await offers().offersSent
        XCTAssertFalse(left.contains { $0.id == id }, "gone at once")
        flushed = await queue.flush()
        XCTAssertEqual(flushed, .done)
        XCTAssertEqual(device.notices.all, [])
        served = try await adult.rest.listProfileOffers().ok.body.json.outgoing
        XCTAssertFalse(served.contains { $0.id == id })
    }

    func testAnActionTheServerRejectsComesBackAsTheServerHasIt() async throws {
        let device = try device()
        try await device.engine.catchUp()
        let kid = try server.profile("Jamie")
        let movie = try server.movie("The Long Way Home")
        let row = { @Sendable (db: Database) in
            try Row.fetchOne(db, sql: "SELECT * FROM item WHERE id = ?", arguments: [movie])?.description
        }
        let before = try await device.replica.read(row)
        try await device.queue.setAudience(.kids, for: movie, as: kid.id)
        let optimistic = try await device.replica.read { db in
            try String.fetchOne(db, sql: "SELECT audience FROM item WHERE id = ?", arguments: [movie])
        }
        XCTAssertEqual(optimistic, "kids")

        try await device.engine.catchUp()

        let after = try await device.replica.read(row)
        XCTAssertEqual(after, before, "the server's row again")
        XCTAssertEqual(device.notices.all, ["setAudience forbidden"])
        let served = try await server.adult.rest.getItem(path: .init(itemId: movie)).ok.body.json
        XCTAssertNil(served.audience)
    }

    // MARK: 6. Idempotency

    func testABatchSentTwiceChangesTheServerOnce() async throws {
        let device = try device()
        try await device.engine.catchUp()
        let adult = server.adult
        let movie = try server.movie("Blue Horizon")
        let before = try await Served.watchState(adult.rest, adult.id, movie)?.playCount ?? 0
        try await device.queue.recordPlay(item: movie, edition: nil, as: adult.id, at: Date())
        try await device.queue.putWatchState(false, positionMs: 12_000, item: movie, as: adult.id)
        // Each action's columns but seq, then seq; each touch's columns.
        let sent = try await device.replica.read { db in
            (
                try Row.fetchAll(
                    db,
                    sql: "SELECT uuid, operation_id, method, path, body, profile_id, at, seq "
                        + "FROM queue.action ORDER BY seq"
                ).map { Array($0.databaseValues) },
                try Row.fetchAll(db, sql: "SELECT action, table_name, key1, key2, key3 FROM queue.action_touch")
                    .map { Array($0.databaseValues) }
            )
        }
        let first = await device.queue.flush()
        XCTAssertEqual(first, .done)
        let once = try await Served.watchState(adult.rest, adult.id, movie)
        XCTAssertEqual(once?.playCount, before + 1)

        try await device.replica.write { db in
            for action in sent.0 {
                try db.execute(
                    sql: "INSERT INTO queue.action(uuid, operation_id, method, path, body, profile_id, at) "
                        + "VALUES (?, ?, ?, ?, ?, ?, ?)",
                    arguments: StatementArguments(action.dropLast()))
                let seq = db.lastInsertedRowID.databaseValue
                for touch in sent.1 where touch[0] == action.last {
                    try db.execute(
                        sql: "INSERT INTO queue.action_touch VALUES (?, ?, ?, ?, ?)",
                        arguments: StatementArguments([seq] + touch.dropFirst()))
                }
            }
        }
        let second = await device.queue.flush()
        XCTAssertEqual(second, .done)
        let twice = try await Served.watchState(adult.rest, adult.id, movie)
        XCTAssertEqual(twice, once, "answered as before")
        XCTAssertEqual(device.notices.all, [])
        try await device.engine.catchUp()
        let mine = try await device.replica.read { db in
            try Row.fetchOne(
                db, sql: "SELECT * FROM watch_state WHERE account_id = ? AND item_id = ?",
                arguments: [adult.id, movie]
            ).map(ReplicaRows.watchState)
        }
        XCTAssertEqual(mine, once)
    }

    // MARK: 7. Restart

    func testAReopenedReplicaResumesByDiffAndKeepsWhatIsQueuedAcrossASnapshot() async throws {
        let adult = server.adult
        let movie = try server.movie("Aurora")
        let directory: URL
        do {
            let first = try device()
            directory = first.directory
            try await first.engine.catchUp()
            try await first.queue.putWatchState(false, positionMs: 7_000, item: movie, as: adult.id)
        }
        _ = try await adult.rest.putWatchState(
            path: .init(profileId: adult.id, itemId: try server.movie("Golden Hour")),
            body: .json(.init(watched: false, positionMs: 31_000, at: Date()))
        ).ok

        let again = try device(in: directory)
        let queued = try await again.queued()
        XCTAssertEqual(queued, 1, "the unsent action outlived the restart")
        let started = ContinuousClock.now
        try await again.engine.catchUp()
        print("sync-e2e: a reopened replica caught up in \(ContinuousClock.now - started)")
        XCTAssertEqual(again.sent.paths(), ["/sync/actions", "/sync/changes"], "the queue, then a diff")
        let resumed = try await Served.watchState(adult.rest, adult.id, movie)?.positionMs
        XCTAssertEqual(resumed, 7_000)

        try await again.queue.putWatchState(false, positionMs: 8_000, item: movie, as: adult.id)
        let snapshot = again.replica.partFile()
        let body = try await adult.rest.getSyncSnapshot(query: .init(schema: 1)).ok.body.applicationVnd_sqlite3
        try await Data(collecting: body, upTo: 64 << 20).write(to: snapshot)
        try again.replica.adopt(snapshot, prepare: ReplicaSearch.build)
        let kept = try await again.queued()
        XCTAssertEqual(kept, 1, "the unsent action outlived a snapshot")
        let sentAfterSwap = await again.queue.flush()
        XCTAssertEqual(sentAfterSwap, .done)
        let swapped = try await Served.watchState(adult.rest, adult.id, movie)?.positionMs
        XCTAssertEqual(swapped, 8_000)
    }

    // MARK: 8. Auth

    func testARevokedDeviceSignsOutInsteadOfRetrying() async throws {
        let token = try await server.signIn("revoked")
        let device = try device(token: token)
        try await device.engine.catchUp()
        _ = try await Client.connect(to: server.url, token: token).signOut().noContent

        let following = Task { await device.engine.follow() }
        try await within(.seconds(20)) { await following.value }
        XCTAssertEqual(device.signOuts.all, ["signOut"])
    }
}
