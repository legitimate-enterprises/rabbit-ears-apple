import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Kids' content and profile settings, read from the replica and written
/// through the queue, offline as online.
@MainActor
final class HouseholdActionsTests: XCTestCase {
    var app: SyncedApp!
    let robin = Fixtures.decode(Fixtures.kid, as: Account.self)

    override func setUp() async throws {
        app = try SyncedApp { db in
            try db.member(1, "Avery")
            try db.member(2, "Robin", kind: "kid", filter: "allow_list", pin: true)
            try db.member(4, "Bea", kind: "kid", filter: "allow_list")
            try db.member(5, "Cal", kind: "kid")
            try db.member(6, "Dee", kind: "kid", filter: "allow_list", household: 8)
            try db.item(30, "movie", "Toy Story", rating: "G")
            try db.item(31, "movie", "Matrix", rating: "R")
            try db.item(33, "channel", "Kids Channel")
            try db.item(34, "movie", "Up", rating: "PG")
            try db.item(35, "movie", "Animatrix", rating: "PG-13")
            try db.item(36, "show", "Mathletes", rating: "TV-14")
            try db.item(37, "season", "Mathletes", parent: 36, season: 1)
            for (kid, item): (UID, UID) in [(2, 34), (2, 33), (2, 30), (4, 30), (5, 30), (6, 30)] {
                try db.allow(item, for: kid)
            }
            try db.item(20, "movie", "Dune", rating: "PG-13")
            try db.item(21, "show", "Bluey", rating: "TV-Y", audience: .everyone)
            try db.item(5, "channel", "Crafts")
        }
        app.routes.routes["POST /profiles/\(UID.n(1))/unlock"] = (.noContent, "")
    }

    override func tearDown() { app.remove() }

    func testPreferencesAreSavedHereAtOnceAndTheProfilesWearThem() async throws {
        let sync = try await app.synced()
        let avery = try XCTUnwrap(app.model.profiles.first)
        try await app.model.choose(avery)
        app.offline()
        try await app.model.savePreferences(for: avery, color: "#5b4a8a", hideKidsContent: true)
        XCTAssertEqual(app.model.activeProfile?.color, "#5B4A8A")
        XCTAssertEqual(app.model.activeProfile?.hideKidsContent, true)
        let color: String? = try await app.value("SELECT color FROM account WHERE id = \(sqlID(1))")
        let card: String? = try await app.value("SELECT color FROM account_card WHERE id = \(sqlID(1))")
        let hiding: Bool? = try await app.value("SELECT hide_kids_content FROM account WHERE id = \(sqlID(1))")
        XCTAssertEqual([color, card], ["#5B4A8A", "#5B4A8A"])
        XCTAssertEqual(hiding, true)

        try await app.model.savePreferences(for: robin, color: nil, hideKidsContent: nil, autoplay: false)
        let kid = try XCTUnwrap(app.model.profiles.first { $0.id == 2 })
        XCTAssertEqual(kid.autoplay, false)
        XCTAssertEqual(kid.color, "#6B3A2E", "no color of its own shows the palette’s for its id")
        XCTAssertNil(kid.hideKidsContent, "a kid has no Hide")
        let stopped: Bool? = try await app.value("SELECT no_autoplay FROM account WHERE id = \(sqlID(2))")
        XCTAssertEqual(stopped, true)
        let queued = try await app.queued()
        XCTAssertEqual(
            queued,
            [
                "setProfilePreferences PUT /profiles/\(UID.n(1))/preferences",
                "setProfilePreferences PUT /profiles/\(UID.n(2))/preferences",
            ])
        let touched = try await app.touched()
        XCTAssertEqual(touched, ["account \(UID.n(1))", "account_card \(UID.n(1))", "account \(UID.n(2))"])

        app.routes.failure = nil
        _ = await sync.queue.flush()
        let bodies = app.sentBodies()
        XCTAssertEqual(bodies.first?["color"] as? String, "#5B4A8A")
        XCTAssertEqual(bodies.first?["hideKidsContent"] as? Bool, true)
        XCTAssertNil(bodies.first?["autoplay"])
        XCTAssertEqual(bodies.last?["autoplay"] as? Bool, false)
        XCTAssertNil(bodies.last?["color"])
    }

    func testSkipAmountsAreSavedHereAtOnceAndEachDirectionKeepsItsOwn() async throws {
        let sync = try await app.synced()
        try await app.model.choose(try XCTUnwrap(app.model.profiles.first))
        app.offline()
        try await app.model.savePreferences(
            for: robin, color: nil, hideKidsContent: nil, skipForward: ._30, skipBack: ._20)
        let kid = try XCTUnwrap(app.model.profiles.first { $0.id == 2 })
        XCTAssertEqual([kid.skipForward, kid.skipBack], [._30, ._20])
        XCTAssertEqual(app.model.activeProfile.map { [$0.skipForward, $0.skipBack] }, [._10, ._10])
        let forward: Int? = try await app.value("SELECT skip_forward_seconds FROM account WHERE id = \(sqlID(2))")
        let back: Int? = try await app.value("SELECT skip_back_seconds FROM account WHERE id = \(sqlID(2))")
        XCTAssertEqual([forward, back], [30, 20])

        app.routes.failure = nil
        _ = await sync.queue.flush()
        let body = try XCTUnwrap(app.sentBodies().last)
        XCTAssertEqual(body["skipForwardSeconds"] as? Int, 30)
        XCTAssertEqual(body["skipBackSeconds"] as? Int, 20)
        XCTAssertNil(body["autoplay"])
    }

    func testLanguagesAreSavedHereAtOnceAndAnEmptyOneBlanksIt() async throws {
        let sync = try await app.synced()
        try await app.model.choose(try XCTUnwrap(app.model.profiles.first))
        app.offline()
        try await app.model.savePreferences(
            for: robin, color: nil, hideKidsContent: nil, audioLanguage: "fra", subtitleLanguage: "eng")
        var kid = try XCTUnwrap(app.model.profiles.first { $0.id == 2 })
        XCTAssertEqual([kid.audioLanguage, kid.subtitleLanguage], ["fra", "eng"])
        XCTAssertNil(app.model.activeProfile?.audioLanguage, "another profile’s are its own")
        try await app.model.savePreferences(for: robin, color: nil, hideKidsContent: nil, subtitleLanguage: "")
        kid = try XCTUnwrap(app.model.profiles.first { $0.id == 2 })
        XCTAssertEqual(kid.audioLanguage, "fra", "nil keeps it")
        XCTAssertNil(kid.subtitleLanguage, "empty blanks it")
        let subtitle: String? = try await app.value("SELECT subtitle_language FROM account WHERE id = \(sqlID(2))")
        XCTAssertNil(subtitle)

        app.routes.failure = nil
        _ = await sync.queue.flush()
        let bodies = app.sentBodies().suffix(2)
        XCTAssertEqual(bodies.first?["audioLanguage"] as? String, "fra")
        XCTAssertEqual(bodies.first?["subtitleLanguage"] as? String, "eng")
        XCTAssertEqual(bodies.last?["subtitleLanguage"] as? String, "")
        XCTAssertNil(bodies.last?["audioLanguage"])
    }

    func testAnActiveKidSavesTheirOwnAutoplayAndSkipAmountsAsThemselves() async throws {
        _ = try await app.synced()
        app.routes.routes["POST /profiles/\(UID.n(2))/unlock"] = (.noContent, "")
        try await app.model.choose(try XCTUnwrap(app.model.profiles.first { $0.id == 2 }), pin: "1234")
        app.offline()
        let kid = try XCTUnwrap(app.model.activeProfile)
        try await app.model.savePreferences(
            for: kid, color: nil, hideKidsContent: nil, autoplay: false, skipForward: ._30, skipBack: ._20)
        let saved = try XCTUnwrap(app.model.activeProfile)
        XCTAssertEqual(saved.autoplay, false)
        XCTAssertEqual([saved.skipForward, saved.skipBack], [._30, ._20])
        let acting: UID? = try await app.value("SELECT profile_id FROM queue.action")
        XCTAssertEqual(acting, 2, "sent as the kid, whom the server lets set their own")
    }

    /// Continue watching is never among them; each kind's place and switch is the profile's.
    func testHomeRowsAreSavedHereAtOnceInTheirOrderAndTheProfileWearsThem() async throws {
        let sync = try await app.synced()
        try await app.model.choose(try XCTUnwrap(app.model.profiles.first))
        app.offline()
        let rows: [HomeRowSetting] = [
            .init(kind: .recentlyAdded, enabled: true), .init(kind: .nextUp, enabled: false),
            .init(kind: .onNow, enabled: true), .init(kind: .occasion, enabled: true),
            .init(kind: .newVideos, enabled: true),
        ]
        try await app.model.savePreferences(for: robin, color: nil, hideKidsContent: nil, homeRows: rows)
        XCTAssertEqual(app.model.profiles.first { $0.id == 2 }?.homeRows, rows)
        let stored = try await sync.replica.read { db in
            try String.fetchAll(
                db, sql: "SELECT kind || ' ' || enabled FROM profile_home_row WHERE account_id = ? ORDER BY position",
                arguments: [UID.n(2)])
        }
        XCTAssertEqual(stored, ["recently_added 1", "next_up 0", "on_now 1", "occasion 1", "new_videos 1"])

        app.routes.failure = nil
        _ = await sync.queue.flush()
        let sent = try XCTUnwrap(app.sentBodies().last?["homeRows"] as? [[String: Any]])
        XCTAssertEqual(sent.compactMap { $0["kind"] as? String }.first, "recently_added")
        XCTAssertEqual(sent.compactMap { $0["enabled"] as? Bool }, [true, false, true, true, true])
        XCTAssertNil(app.sentBodies().last?["color"])
    }

    /// A save would drop the row this client does not know, so none is made.
    func testHomeRowsOfAKindThisClientDoesNotKnowAreNotSaved() async throws {
        let sync = try await app.synced()
        try await app.model.choose(try XCTUnwrap(app.model.profiles.first))
        app.offline()
        var robin = robin
        robin.homeRows = [.init(kind: .unknown("weather"), enabled: true), .init(kind: .nextUp, enabled: true)]
        do {
            try await app.model.saveHomeRows(of: robin) { $0[0].enabled = false }
            XCTFail("saved over a row it does not know")
        } catch {
            XCTAssertEqual(error as? AppError, .server(AppModel.unknownHomeRows))
        }
        let queued = try await sync.replica.read { try Int.fetchOne($0, sql: ActionQueue.changesQueued) }
        XCTAssertEqual(queued, 0)
    }

    func testTheAudienceIsTheItemsOwnRowNullWhenCleared() async throws {
        let queue = try await app.synced().queue
        app.offline()
        try await queue.setAudience(.kids, for: 20, as: 1)
        try await queue.setAudience(nil, for: 21, as: 1)
        try await queue.setAudience(.everyone, for: 5, as: 1)
        let dune: String? = try await app.value("SELECT audience FROM item WHERE id = \(sqlID(20))")
        let bluey: String? = try await app.value("SELECT audience FROM item WHERE id = \(sqlID(21))")
        let crafts: String? = try await app.value("SELECT audience FROM item WHERE id = \(sqlID(5))")
        XCTAssertEqual(dune, "kids")
        XCTAssertNil(bluey, "the rating decides again")
        XCTAssertEqual(crafts, "everyone")
        let queued = try await app.queued()
        XCTAssertEqual(
            queued,
            [
                "setAudience PUT /items/\(UID.n(20))/audience",
                "clearAudience DELETE /items/\(UID.n(21))/audience",
                "setAudience PUT /items/\(UID.n(5))/audience",
            ])
        let touched = try await app.touched()
        XCTAssertEqual(touched, ["item \(UID.n(20))", "item \(UID.n(21))", "item \(UID.n(5))"])
        app.routes.failure = nil
        _ = await queue.flush()
        XCTAssertEqual(app.sentBodies().map { $0["audience"] as? String }, ["kids", "everyone"])
    }

    /// A whole action's items and six more, uid.N(100) on.
    static let ids = (100..<(106 + ActionQueue.itemsLimit)).map(UID.n)

    func testASelectionsAudienceIsSentInBatchesOfTheItemsLimit() async throws {
        app.remove()
        app = try SyncedApp { db in
            for id in Self.ids { try db.item(id, "movie", "T\(id)", rating: "G") }
        }
        let sync = try await app.synced()
        app.offline()
        try await sync.queue.setAudiences(.adults, for: Self.ids, as: 1)
        let marked: Int? = try await app.value("SELECT count(*) FROM item WHERE audience = 'adults'")
        XCTAssertEqual(marked, ActionQueue.itemsLimit + 6)
        let queued = try await app.queued()
        XCTAssertEqual(queued, Array(repeating: "setAudiences PUT /items/audience/batch", count: 2))
        app.routes.failure = nil
        _ = await sync.queue.flush()
        let ids = app.sentBodies().map { ($0["itemIds"] as? [String]) ?? [] }
        let sent = Self.ids.map(\.description)
        XCTAssertEqual(ids, [Array(sent[..<ActionQueue.itemsLimit]), Array(sent[ActionQueue.itemsLimit...])])
        XCTAssertEqual(app.sentBodies().first?["audience"] as? String, "adults")
    }
}
