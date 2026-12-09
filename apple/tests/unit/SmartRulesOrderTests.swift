import Foundation
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class SmartRulesOrderTests: XCTestCase {
    private var synced: SyncedReplica!
    private var transport: RoutingTransport { synced.transport }

    override func setUp() async throws {
        synced = try SyncedReplica { db in
            try db.account(1, "Avery")
            try db.playlist(4, "Movie night")
        }
        addTeardownBlock { [synced] in await synced?.remove() }
        transport.respond = { sent in sent.path == "/sync/actions" ? ActionQueueCase.answer(sent) : nil }
    }

    private func editor(_ target: SmartTarget) -> SmartRulesEditor {
        SmartRulesEditor(target: target, client: synced.client, queue: synced.queue, profileId: 1)
    }

    private static let rulesPath = "/profiles/\(UID.n(1))/playlists/\(UID.n(4))/rules"

    func testOrderOffersTheKindsNumberFieldsAndNamesTheDirections() {
        XCTAssertEqual(
            editor(.newPlaylist(name: "A", kind: .movies)).orderFields, [.year, .runtime, .playCount])
        XCTAssertEqual(
            editor(.newPlaylist(name: "A", kind: .tv)).orderFields, [.season, .episode, .year, .runtime, .playCount])
        XCTAssertEqual(
            editor(.newPlaylist(name: "A", kind: .music)).orderFields, [.year, .duration, .playCount])
        XCTAssertEqual(SmartRulesEditor.directions(for: .year), ["lowest first", "highest first"])
        XCTAssertEqual(SmartRulesEditor.directions(for: .lastPlayed), ["most recent first", "least recent first"])
    }

    func testTheBodyOrdersByAFieldAndLimitsOnlyWhenAsked() {
        let rules = editor(.newPlaylist(name: "A", kind: .movies))
        XCTAssertEqual(rules.body.order, .init(descending: false), "the usual order, all titles")
        rules.descending = true
        XCTAssertEqual(rules.body.order, .init(descending: false), "a direction needs a field")
        rules.orderField = .runtime
        rules.limit = " 25 "
        XCTAssertEqual(rules.body.order, .init(field: .runtime, descending: true, limit: 25))
    }

    func testTheLimitMustBeAWholeNumberFrom1To1000OrBlank() async {
        let rules = editor(.newPlaylist(name: "A", kind: .movies))
        rules.groups[0].conditions[0].value = "x"
        for bad in ["0", "1001", "-3", "+5", "2.5", "ten"] {
            rules.limit = bad
            let saved = await rules.save()
            XCTAssertFalse(saved)
            XCTAssertEqual(rules.orderError, "Enter a whole number from 1 to 1000, or leave it blank.", bad)
        }
        for good in ["", " ", "1", "1000"] {
            rules.limit = good
            _ = await rules.save()
            XCTAssertNil(rules.orderError, good)
        }
    }

    func testEditingReadsTheOrderAndSavesItBackWithItsPlayDays() async throws {
        let stored =
            #"{"match":"all","groups":[{"match":"all","conditions":["#
            + #"{"field":"genre","operator":"is","text":"Drama"}]}],"#
            + #""order":{"field":"playCount","descending":true,"limit":40,"playDays":90}}"#
        transport.routes["GET \(Self.rulesPath)"] = (.ok, stored)
        transport.routes["PUT \(Self.rulesPath)"] = (.ok, stored)
        var playlist = Fixtures.decode(Fixtures.playlist(4, "Movie night", kind: "movies"), as: Playlist.self)
        playlist.smart = true
        let rules = editor(.playlist(playlist))
        await rules.load()
        XCTAssertEqual(rules.orderField, .playCount)
        XCTAssertTrue(rules.descending)
        XCTAssertEqual(rules.limit, "40")
        rules.orderField = nil
        rules.limit = ""
        XCTAssertEqual(rules.body.order, .init(descending: false, playDays: 90), "playDays is never dropped")
        rules.orderField = .year
        rules.limit = "10"
        let saved = await rules.save()
        XCTAssertTrue(saved, "\(rules.error ?? "")")
        let order = try XCTUnwrap(transport.json(.put, Self.rulesPath)?["order"] as? [String: Any])
        XCTAssertEqual(order["field"] as? String, "year")
        XCTAssertEqual(order["limit"] as? Int, 10)
        XCTAssertEqual(order["playDays"] as? Int, 90)
    }

    func testAnOrderRefusalShowsUnderTheOrder() async throws {
        let refusal =
            #"{"code":"bad_request","message":"invalid request","fields":["#
            + #"{"field":"order.limit","message":"too many"}]}"#
        transport.respond = { sent in
            switch (sent.method, sent.path) {
            case (.post, "/sync/actions"): ActionQueueCase.answer(sent)
            case (.put, let path) where path.hasSuffix("/rules"): (.badRequest, refusal)
            default: nil
            }
        }
        let rules = editor(.newPlaylist(name: "A", kind: .movies))
        rules.groups[0].conditions[0].value = "x"
        let saved = await rules.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(rules.orderError, "too many")
        XCTAssertNil(rules.error)
    }
}
