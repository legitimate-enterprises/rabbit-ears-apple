import Foundation
import GRDB
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension Database {
    func offerIn(
        _ id: UID, of profile: UID, from: UID, to: UID, created: String, expires: String = "2099-01-01T00:00:00Z"
    ) throws {
        try execute(
            sql: """
                INSERT INTO profile_offer_in(id, profile_id, household_id, from_id, created_at, expires_at, to_id)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, arguments: [id, profile, UID.n(8), from, Self.ms(created), Self.ms(expires), to])
    }

    func offerOut(
        _ id: UID, of profile: UID, from: UID, _ email: String, created: String,
        expires: String = "2099-01-01T00:00:00Z"
    ) throws {
        try execute(
            sql: """
                INSERT INTO profile_offer(id, profile_id, household_id, from_id, email, created_at, expires_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, arguments: [id, profile, UID.n(7), from, email, Self.ms(created), Self.ms(expires)])
    }

    func declineOffer(_ offer: UID, by account: UID) throws {
        try execute(sql: "INSERT INTO profile_offer_decline VALUES (?, ?, 1000)", arguments: [account, offer])
    }
}

/// Offers of the household's profiles, sent and received, read from the
/// replica and written through the queue, or the server where it does not
/// replay; they show beside friends.
@MainActor
final class ProfileOffersTests: XCTestCase {
    var app: SyncedApp!

    override func setUp() async throws {
        app = try SyncedApp { db in
            try db.member(1, "Avery")
            try db.member(2, "Robin", kind: "kid", pin: true)
            try db.member(3, "Cy")
            try db.friend(12, "Gone", revoked: true)
            try db.friend(13, "Invited", pending: true)
            try db.friend(14, "Dana")
            try db.friend(16, "Fay")
            try db.requestIn(40, from: 14, to: 1, created: "2026-02-01T00:00:00Z")
            try db.requestIn(41, from: 16, to: 1, created: "2026-03-01T00:00:00Z")
            try db.friend(20, "Pip")
            try db.friend(21, "Quinn", color: "#2E6B5B")
            try db.offerIn(60, of: 20, from: 14, to: 1, created: "2026-02-01T00:00:00Z")
            try db.offerIn(61, of: 21, from: 16, to: 1, created: "2026-03-01T00:00:00Z")
            try db.offerIn(
                62, of: 20, from: 16, to: 1, created: "2025-12-01T00:00:00Z", expires: "2025-12-31T00:00:00Z")
            try db.offerIn(63, of: 21, from: 14, to: 1, created: "2026-03-02T00:00:00Z")
            try db.offerIn(64, of: 20, from: 14, to: 3, created: "2026-03-03T00:00:00Z")
            try db.offerIn(65, of: 12, from: 14, to: 1, created: "2026-03-04T00:00:00Z")
            try db.offerIn(66, of: 13, from: 14, to: 1, created: "2026-03-05T00:00:00Z")
            try db.offerIn(67, of: 99, from: 14, to: 1, created: "2026-03-06T00:00:00Z")
            try db.declineOffer(63, by: 1)
            try db.sees(1, 12, 13, 14, 16, 20, 21)
            // From someone Avery does not see, and of a profile she does not see.
            try db.friend(22, "Unseen")
            try db.friend(23, "Unseen too")
            try db.offerIn(68, of: 20, from: 22, to: 1, created: "2026-03-07T00:00:00Z")
            try db.offerIn(69, of: 23, from: 14, to: 1, created: "2026-03-08T00:00:00Z")
            try db.offerOut(70, of: 2, from: 1, "pat@example.test", created: "2026-02-01T00:00:00Z")
            try db.offerOut(71, of: 2, from: 3, "Lee@Example.test", created: "2026-04-01T00:00:00Z")
            try db.offerOut(
                72, of: 1, from: 1, "old@example.test", created: "2025-12-01T00:00:00Z", expires: "2025-12-31T00:00:00Z"
            )
        }
        app.routes.routes["POST /profiles/\(UID.n(2))/unlock"] = (.noContent, "")
    }

    override func tearDown() { app.remove() }

    private func loaded() async throws -> FriendsModel {
        _ = try await app.synced()
        let model = FriendsModel(app: app.model)
        await model.load()
        return model
    }

    func testOffersReceivedAreTheActiveAdultsOwnLiveOnesNewestFirst() async throws {
        let model = try await loaded()
        XCTAssertEqual(
            model.offers.map(\.id), [61, 60],
            "not another member's, expired, declined, nor of a profile revoked, pending or missing")
        XCTAssertEqual(
            model.offers.map(\.text),
            ["Fay offers to share Quinn with your household", "Dana offers to share Pip with your household"])
        XCTAssertEqual(model.offers.first?.profile.rgb, 0x2E6B5B, "the profile offered wears its own color")
        XCTAssertEqual(model.offers.last?.profile.rgb, ProfilePalette.placeholder(20))
        XCTAssertEqual(model.householdOffers, model.offers, "Household shows them to an adult of it")
        XCTAssertEqual(model.waiting, 2, "the two friend requests; offers wait in Household")
    }

    func testOffersSentAreTheHouseholdsUnexpiredOnesNewestFirstWithTheirProfile() async throws {
        let model = try await loaded()
        XCTAssertEqual(model.offersSent.map(\.id), [71, 70], "whichever adult of the household sent it")
        XCTAssertEqual(model.offersSent.map(\.email), ["Lee@Example.test", "pat@example.test"])
        let lines = model.offersSent.map(\.dates)
        XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("Robin · Sent ") && $0.contains(" · Expires ") }, "\(lines)")
    }

    func testAnAdultOfTheHouseholdSharesItsKidsItselfAndAdultsWhoseHouseholdItIs() async throws {
        let cy = Fixtures.account(3, "Cy")
        let vi = Fixtures.shared(Fixtures.account(4, "Vi"), present: true)
        let me = Fixtures.me.replacingOccurrences(
            of: Fixtures.kid + "]", with: Fixtures.kid + ",\(cy),\(vi)]")
        app.remove()
        app = try SyncedApp(signIn: #"{"token":"tok-1","me":\#(me)}"#)
        app.routes.routes["GET /me"] = (.ok, me)
        let model = try await loaded()
        XCTAssertEqual(model.shareable.map(\.name), ["Avery", "Robin", "Cy"], "not one only visiting")
    }

    func testAVisitingAdultIsOfferedProfilesButSharesNoneAndSeesNoneSent() async throws {
        let me = Fixtures.shared(Fixtures.me, households: 2, present: true)
        app.remove()
        app = try SyncedApp(signIn: #"{"token":"tok-1","me":\#(me)}"#) { db in
            try db.member(1, "Avery")
            try db.friend(14, "Dana")
            try db.friend(20, "Pip")
            try db.sees(1, 14, 20)
            try db.offerIn(60, of: 20, from: 14, to: 1, created: "2026-02-01T00:00:00Z")
            try db.offerOut(70, of: 2, from: 1, "pat@example.test", created: "2026-02-01T00:00:00Z")
        }
        app.routes.routes["GET /me"] = (.ok, me)
        let model = try await loaded()
        XCTAssertEqual(model.offers.map(\.id), [60])
        XCTAssertEqual(model.householdOffers, [], "Household shows a visitor none")
        XCTAssertEqual(model.offersSent, [])
        XCTAssertEqual(model.shareable, [])
    }

    func testAKidHasNoOffersAndSharesNothing() async throws {
        _ = try await app.synced()
        let robin = try XCTUnwrap(app.model.profiles.first { $0.id == 2 })
        try await app.model.choose(robin, pin: "1234")
        let model = FriendsModel(app: app.model)
        await model.load()
        XCTAssertEqual([model.offers.count, model.offersSent.count, model.shareable.count], [0, 0, 0])
        try await model.offer(robin, to: "pat@example.test")
        XCTAssertFalse(app.routes.paths(.post).contains("/household/offers"))
        let queued = try await app.queued()
        XCTAssertEqual(queued, [])
    }

    func testEveryAcceptedOfferSaysTheSameLine() async throws {
        let model = try await loaded()
        let robin = try XCTUnwrap(model.shareable.first { $0.id == 2 })
        app.routes.routes["POST /household/offers"] = (.accepted, Self.outgoing(80, "new@example.test"))
        try await model.offer(robin, to: " new@example.test ")
        XCTAssertEqual(model.notice, "If they're on this server, they'll get your offer.")
        let body = try XCTUnwrap(app.routes.json(.post, "/household/offers"))
        XCTAssertEqual(body["email"] as? String, "new@example.test")
        XCTAssertEqual(body["profileId"] as? String, UID.n(2).description)
        XCTAssertNotNil(body["id"] as? String)
    }

    func testOfferingAProfileToItsOwnLiveOfferSendsNothingAndSaysTheSame() async throws {
        let model = try await loaded()
        let robin = try XCTUnwrap(model.shareable.first { $0.id == 2 })
        try await model.offer(robin, to: "PAT@example.test")
        XCTAssertEqual(model.notice, FriendsText.offerSent)
        XCTAssertFalse(app.routes.paths(.post).contains("/household/offers"))
        let avery = try XCTUnwrap(model.shareable.first { $0.id == 1 })
        app.routes.routes["POST /household/offers"] = (.accepted, Self.outgoing(81, "pat@example.test"))
        try await model.offer(avery, to: "pat@example.test")
        XCTAssertTrue(app.routes.paths(.post).contains("/household/offers"), "another profile to the email is sent")
    }

    func testAnOfferToAMalformedEmailOrTooManySaysSoInline() async throws {
        let model = try await loaded()
        let robin = try XCTUnwrap(model.shareable.first { $0.id == 2 })
        for (status, code, line) in [
            (HTTPResponse.Status.badRequest, "bad_request", "Enter a valid email address."),
            (.tooManyRequests, "too_many_requests", "You've sent a lot of offers today. Try again later."),
        ] {
            app.routes.routes["POST /household/offers"] = (status, Fixtures.error(code))
            do {
                try await model.offer(robin, to: "new@example.test")
                XCTFail("sent")
            } catch {
                XCTAssertEqual(error.localizedDescription, line)
            }
        }
        do {
            try await model.offer(robin, to: "pat@")
            XCTFail("sent")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Enter a valid email address.")
        }
        XCTAssertEqual(app.routes.paths(.post).filter { $0 == "/household/offers" }.count, 2)
        XCTAssertNil(model.notice)
    }

    func testOfflineAnOfferIsQueuedAndShownAtOnce() async throws {
        let model = try await loaded()
        let robin = try XCTUnwrap(model.shareable.first { $0.id == 2 })
        app.offline()
        try await model.offer(robin, to: " new@example.test ")
        XCTAssertEqual(model.notice, FriendsText.offerSent)
        let sent = try XCTUnwrap(model.offersSent.first)
        XCTAssertEqual(sent.email, "new@example.test")
        XCTAssertEqual(sent.profileName, "Robin")
        XCTAssertEqual(sent.expiresAt.timeIntervalSince(sent.createdAt), 30 * 86400, accuracy: 0.001)
        let queued = try await app.queued()
        XCTAssertEqual(queued, ["sendProfileOffer POST /household/offers"])
        let touched = try await app.touched()
        XCTAssertEqual(touched, ["profile_offer \(sent.id)"])
    }

    func testDeclineAndWithdrawOfOffersAreQueuedAndApplyHereAtOnce() async throws {
        let model = try await loaded()
        app.offline()
        await model.decline(try XCTUnwrap(model.offers.first { $0.id == 60 }))
        XCTAssertEqual(model.offers.map(\.id), [61])
        await model.withdraw(try XCTUnwrap(model.offersSent.first { $0.id == 70 }))
        XCTAssertEqual(model.offersSent.map(\.id), [71])
        XCTAssertNil(model.error)
        let queued = try await app.queued()
        XCTAssertEqual(
            queued,
            [
                "deleteProfileOffer DELETE /household/offers/\(UID.n(60))",
                "deleteProfileOffer DELETE /household/offers/\(UID.n(70))",
            ])
        let touched = try await app.touched()
        XCTAssertEqual(touched, ["profile_offer_decline \(UID.n(1))/\(UID.n(60))", "profile_offer \(UID.n(70))"])
    }

    func testAcceptingAnOfferIsMadeOnTheServerAndNeverQueued() async throws {
        let model = try await loaded()
        app.routes.routes["POST /household/offers/\(UID.n(61))/accept"] = (.noContent, "")
        await model.accept(try XCTUnwrap(model.offers.first { $0.id == 61 }))
        XCTAssertEqual(model.offers.map(\.id), [60])
        XCTAssertNil(model.error)
        XCTAssertNil(model.notice)

        app.offline()
        await model.accept(try XCTUnwrap(model.offers.first))
        XCTAssertEqual(model.error, AppError.unreachable.localizedDescription)
        XCTAssertEqual(model.offers.map(\.id), [60], "still there to accept online")
        let queued = try await app.queued()
        XCTAssertEqual(queued, [])
    }

    func testAnOfferAcceptRefusedRemovesTheRowAndOnlyAConflictSaysWhy() async throws {
        let model = try await loaded()
        app.routes.routes["POST /household/offers/\(UID.n(61))/accept"] = (.notFound, Fixtures.error("not_found"))
        await model.accept(try XCTUnwrap(model.offers.first { $0.id == 61 }))
        XCTAssertEqual(model.offers.map(\.id), [60])
        XCTAssertNil(model.notice)
        XCTAssertNil(model.error)
        app.routes.routes["POST /household/offers/\(UID.n(60))/accept"] = (.conflict, Fixtures.error("conflict"))
        await model.accept(try XCTUnwrap(model.offers.first))
        XCTAssertEqual(model.offers, [])
        XCTAssertEqual(model.notice, "Pip can no longer be added.")
        XCTAssertNil(model.error)
    }

    private static func outgoing(_ id: Int, _ email: String) -> String {
        #"{"id":"\#(UID.n(id))","profileId":"\#(UID.n(2))","profileName":"Robin","profileKind":"kid","#
            + #""fromProfileId":"\#(UID.n(1))","fromName":"Avery","email":"\#(email)","#
            + #""createdAt":"2026-06-01T00:00:00Z","expiresAt":"2026-07-01T00:00:00Z"}"#
    }
}
