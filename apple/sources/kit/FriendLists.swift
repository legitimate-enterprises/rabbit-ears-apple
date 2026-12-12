import Foundation
import GRDB
import RabbitEarsAPI

/// The active adult's requests, friends and offers received, and the
/// household's offers sent, as the replica holds them, which are what
/// listFriendRequests, listFriends and listProfileOffers answer them. The
/// replica is the household's, so rows of its other members are left out.
public struct FriendLists: Sendable, Equatable {
    public var received: [ReceivedFriendRequest] = []
    public var sent: [SentFriendRequest] = []
    public var friends: [FriendCard] = []
    public var offers: [ReceivedProfileOffer] = []
    public var offersSent: [SentProfileOffer] = []

    public init() {}

    /// Received leaves out what is expired, declined, from a friend, or
    /// from a sender whose card is missing or revoked, which accepting
    /// would refuse; offers, those of a profile whose card is missing,
    /// pending or revoked. A purged row lags its expiry by up to an hour.
    public static func read(_ db: Database, for me: UID, at now: Date) throws -> FriendLists {
        var lists = FriendLists()
        let at = ActionQueue.ms(now)
        lists.received = try Row.fetchAll(
            db,
            sql: """
                SELECT r.id, r.from_id, c.name, c.color FROM friend_request_in r
                JOIN account_card c ON c.id = r.from_id AND c.revoked_at IS NULL
                WHERE r.to_id = ?1 AND r.expires_at > ?2 AND \(ReplicaRows.sees("?1", "r.from_id"))
                    AND NOT EXISTS (SELECT 1 FROM friend_request_decline d
                        WHERE d.account_id = ?1 AND d.request_id = r.id)
                    AND NOT EXISTS (SELECT 1 FROM friendship f
                        WHERE (f.a_id = ?1 AND f.b_id = r.from_id) OR (f.b_id = ?1 AND f.a_id = r.from_id))
                ORDER BY r.created_at DESC, r.id DESC
                """, arguments: [me, at]
        ).map { .init(id: $0["id"], from: .init(id: $0["from_id"], name: $0["name"], color: $0["color"])) }
        lists.sent = try Row.fetchAll(
            db,
            sql: """
                SELECT id, email, created_at, expires_at FROM friend_request WHERE from_id = ? AND expires_at > ?
                ORDER BY created_at DESC, id DESC
                """, arguments: [me, at]
        ).map {
            .init(
                id: $0["id"], email: $0["email"], createdAt: Self.date($0["created_at"]),
                expiresAt: Self.date($0["expires_at"]))
        }
        lists.friends = try Row.fetchAll(
            db,
            sql: """
                SELECT c.id, c.name, c.color, e.email, f.created_at FROM friendship f
                JOIN account_card c ON c.id = CASE WHEN f.a_id = ?1 THEN f.b_id ELSE f.a_id END
                LEFT JOIN friend_card e ON e.id = c.id
                WHERE (f.a_id = ?1 OR f.b_id = ?1) AND c.revoked_at IS NULL AND NOT COALESCE(c.pending, 0)
                    AND \(ReplicaRows.sees("?1", "c.id"))
                ORDER BY c.name COLLATE NOCASE, c.id
                """, arguments: [me]
        ).map {
            .init(
                id: $0["id"], name: $0["name"], color: $0["color"], email: $0["email"],
                since: ($0["created_at"] as Int64?).map(Self.date))
        }
        try readOffers(db, for: me, at: at, into: &lists)
        return lists
    }

    private static func readOffers(_ db: Database, for me: UID, at: Int64, into lists: inout FriendLists) throws {
        lists.offers = try Row.fetchAll(
            db,
            sql: """
                SELECT o.id, o.profile_id, p.name, p.color, f.name AS from_name FROM profile_offer_in o
                JOIN account_card p ON p.id = o.profile_id AND p.revoked_at IS NULL AND NOT COALESCE(p.pending, 0)
                JOIN account_card f ON f.id = o.from_id
                WHERE o.to_id = ?1 AND o.expires_at > ?2
                    AND \(ReplicaRows.sees("?1", "o.profile_id")) AND \(ReplicaRows.sees("?1", "o.from_id"))
                    AND NOT EXISTS (SELECT 1 FROM profile_offer_decline d
                        WHERE d.account_id = ?1 AND d.offer_id = o.id)
                ORDER BY o.created_at DESC, o.id DESC
                """, arguments: [me, at]
        ).map {
            .init(
                id: $0["id"], profile: .init(id: $0["profile_id"], name: $0["name"], color: $0["color"]),
                fromName: $0["from_name"])
        }
        lists.offersSent = try Row.fetchAll(
            db,
            sql: """
                SELECT o.id, o.email, c.name, o.created_at, o.expires_at FROM profile_offer o
                JOIN account_card c ON c.id = o.profile_id
                WHERE o.expires_at > ?2 AND (c.id = ?1 OR \(ReplicaRows.sees("?1", "c.id")))
                ORDER BY o.created_at DESC, o.id DESC
                """, arguments: [me, at]
        ).map {
            .init(
                id: $0["id"], email: $0["email"], profileName: $0["name"], createdAt: Self.date($0["created_at"]),
                expiresAt: Self.date($0["expires_at"]))
        }
    }

    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
}
