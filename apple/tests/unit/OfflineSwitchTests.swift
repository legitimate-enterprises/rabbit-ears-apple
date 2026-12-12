import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A device in use switches offline only to a profile the replica says has no PIN.
@MainActor
final class OfflineSwitchTests: XCTestCase {
    static let sam = Fixtures.account(3, "Sam", kind: "kid")
    static let me = Fixtures.me.replacingOccurrences(of: "\(Fixtures.kid)]", with: "\(Fixtures.kid),\(sam)]")
    var app: SyncedApp!

    override func setUp() async throws {
        app = try SyncedApp(signIn: #"{"token":"tok-1","me":\#(Self.me)}"#) { db in
            try db.member(1, "Avery")
            try db.member(2, "Robin", kind: "kid", pin: true)
            try db.member(3, "Sam", kind: "kid")
        }
        app.routes.routes["GET /me"] = (.ok, Self.me)
        app.routes.routes["POST /profiles/\(UID.n(2))/unlock"] = (.noContent, "")
        app.routes.routes["POST /profiles/\(UID.n(3))/unlock"] = (.noContent, "")
        _ = try await app.synced()
    }

    override func tearDown() { app.remove() }

    private func profile(_ id: UID) throws -> Account { try XCTUnwrap(app.model.profiles.first { $0.id == id }) }

    func testOfflineAProfileWithoutAPinIsSwitchedToHereAlone() async throws {
        app.offline()
        try await app.model.choose(profile(3))
        XCTAssertEqual(app.model.phase, .browsing)
        XCTAssertEqual(app.model.activeProfile?.id, 3)
        XCTAssertEqual(app.model.serverActiveProfile?.id, 3, "household writes act as it")
        XCTAssertFalse(app.model.locked)

        let next = app.relaunch()
        await next.restore()
        XCTAssertEqual(next.phase, .browsing, "the next launch offline continues as it")
        XCTAssertEqual(next.activeProfile?.id, 3)
    }

    func testOfflineAProfileWithAPinIsRefusedAsBefore() async throws {
        app.offline()
        do {
            try await app.model.choose(profile(2), pin: "1234")
            XCTFail("unlocked a PIN profile offline")
        } catch {
            XCTAssertEqual(error as? AppError, .unreachable)
        }
        XCTAssertEqual(app.model.phase, .choosingProfile)
        XCTAssertNil(app.model.activeProfile)
    }

    func testOnlineAPickIsTheServersAsBefore() async throws {
        try await app.model.choose(profile(3))
        XCTAssertEqual(app.routes.paths(.post).filter { $0.hasSuffix("/unlock") }, ["/profiles/\(UID.n(3))/unlock"])
        XCTAssertEqual(app.model.activeProfile?.id, 3)
    }

    func testBackOnlineTheServerIsToldTheProfileSwitchedToOfflineAfterWhatWasQueued() async throws {
        app.offline()
        try await queue("a")
        try await app.model.choose(profile(3))
        app.routes.failure = nil
        await app.model.reload()
        XCTAssertEqual(switching(), ["/sync/actions", "/profiles/\(UID.n(3))/unlock"])
        XCTAssertEqual(app.model.serverActiveProfile?.id, 3)
        XCTAssertEqual(app.model.phase, .browsing)
    }

    /// The server refuses a PIN profile's actions once another is active.
    func testOnlineWhatIsQueuedReachesTheServerBeforeTheSwitch() async throws {
        try await queue("a")
        try await app.model.choose(profile(3))
        XCTAssertEqual(switching(), ["/sync/actions", "/profiles/\(UID.n(3))/unlock"])
        XCTAssertEqual(try app.fixture.queuedActions(), [])
    }

    func testAQueueTheServerDoesNotTakeKeepsTheSwitchToThisDevice() async throws {
        try await queue("a")
        app.routes.respond = { [respond = app.routes.respond] sent in
            sent.path == "/sync/actions" ? (.internalServerError, Fixtures.error("internal")) : respond?(sent)
        }
        try await app.model.choose(profile(3))
        XCTAssertEqual(switching(), ["/sync/actions"], "the server keeps the profile the queue acts as")
        XCTAssertEqual(app.model.activeProfile?.id, 3)
        do {
            try await app.model.choose(profile(2), pin: "1234")
            XCTFail("unlocked a PIN profile over an unsent queue")
        } catch {
            XCTAssertEqual(error as? AppError, .unreachable)
        }
    }

    /// The server refuses a PIN profile's actions once the device is locked.
    func testOnlineWhatIsQueuedReachesTheServerBeforeTheLock() async throws {
        try await app.model.choose(profile(3))
        let before = locking().count
        try await queue("a")
        await app.model.switchProfile()
        XCTAssertEqual(Array(locking().dropFirst(before)), ["/sync/actions", "/me/lock"])
        XCTAssertEqual(try app.fixture.queuedActions(), [])
        XCTAssertTrue(app.model.locked)
    }

    func testASharedPlaylistShowsAgainAfterAnOfflineSwitchAwayAndBack() async throws {
        let charlie = UID.n(30)
        app.remove()
        app = try SyncedApp(signIn: #"{"token":"tok-1","me":\#(Self.me)}"#) { db in
            try db.member(1, "Avery")
            try db.member(3, "Sam", kind: "kid")
            try db.card(charlie, "Charlie", household: 9)
            try db.sees(1, charlie)
            try db.item(40, "movie", "Antenna")
            try db.playable(40)
            try db.playlist(50, "Mix", owner: charlie)
            try db.entry(51, in: 50, item: 40, rank: "a")
            try db.share(50, with: 1, "read")
        }
        app.routes.routes["GET /me"] = (.ok, Self.me)
        let replica = try await app.synced().replica
        let shown = { (profile: UID) in
            try await replica.read { db in
                try PlaylistRows.playlists(db, profile: profile).map { "\($0.name) by \($0.ownerName ?? "nobody")" }
            }
        }
        let online = try await shown(1)
        XCTAssertEqual(online, ["Mix by Charlie"])

        app.offline()
        try await app.model.choose(profile(3))
        XCTAssertEqual(app.model.activeProfile?.id, 3)
        let seenBySam = try await replica.read {
            try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM account_card WHERE name = 'Charlie'")
        }
        XCTAssertEqual(seenBySam, 0)
        try await app.model.choose(profile(1))
        XCTAssertEqual(app.model.activeProfile?.id, 1)
        let back = try await shown(1)
        XCTAssertEqual(back, ["Mix by Charlie"], "offline, back as Avery")
        let entries = try await replica.read { try PlaylistRows.entries($0, profile: 1, playlist: 50).count }
        XCTAssertEqual(entries, 1)
    }

    private func queue(_ uuid: String) async throws {
        try await XCTUnwrap(app.model.sync).replica.write { try $0.execute(sql: ReplicaFixture.enqueue(uuid)) }
    }

    private func switching() -> [String] {
        app.routes.paths(.post).filter { $0 == "/sync/actions" || $0.hasSuffix("/unlock") }
    }

    private func locking() -> [String] {
        app.routes.paths(.post).filter { $0 == "/sync/actions" || $0 == "/me/lock" }
    }
}
