import Foundation
import GRDB
import Observation
import RabbitEarsAPI

/// What Friends says. None of it tells whether an email belongs to anyone.
public enum FriendsText {
    /// Every send that the server took says this, whoever holds the email.
    public static let sent = "If they’re on this server, they’ll get your friend request."
    public static let invalidEmail = "Enter a valid email address."
    public static let tooMany = "You’ve sent a lot of requests today. Try again later."
    public static let noLongerAdded = "This person can no longer be added."
    public static let wants = "Wants to be friends"
    public static let none = "No friends yet. Add someone by their email to share playlists and watch together."
    public static let help = "Friends can share playlists and watch together with you. They don’t join your household."
    public static let removeMessage =
        "They won’t be told. Playlists you’ve shared stay shared until you stop sharing them."

    public static let offerSent = "If they’re on this server, they’ll get your offer."
    public static let tooManyOffers = "You’ve sent a lot of offers today. Try again later."

    public static func removeTitle(_ name: String) -> String { "Remove \(name)?" }
    public static func offerHelp(_ name: String) -> String {
        "Offer \(name) to an adult in another household by their email. Once they accept, \(name) appears in "
            + "Who’s watching there with the same watch history, playlists and limits, and the adults there can "
            + "change \(name)’s settings as you can."
    }
    public static func profileNoLongerAdded(_ name: String) -> String { "\(name) can no longer be added." }

    /// The email's syntax alone, once trimmed.
    public static func isEmail(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .wholeMatch(of: /[^@\s]+@[^@\s.]+(\.[^@\s.]+)+/) != nil
    }
}

/// A friend, or the sender of a request: their name and color, and a friend's email and when they became one.
public struct FriendCard: Identifiable, Hashable, Sendable {
    public let id: UID
    public let name: String
    /// 0xRRGGBB; one with no color of its own wears the palette's for its id, as the server shows it.
    public let rgb: UInt32
    public let email: String?
    public let since: Date?
    public var face: PersonFace { PersonFace(id: id, name: name, rgb: rgb) }

    init(id: UID, name: String, color: String?, email: String? = nil, since: Date? = nil) {
        self.id = id
        self.name = name
        rgb = color.flatMap(ProfilePalette.rgb) ?? ProfilePalette.placeholder(id)
        self.email = email
        self.since = since
    }
}

public struct ReceivedFriendRequest: Identifiable, Hashable, Sendable {
    public let id: UID
    public let from: FriendCard
    public var name: String { from.name }
    public var rgb: UInt32 { from.rgb }
}

/// A request as its sender wrote it, the same whatever became of it.
public struct SentFriendRequest: Identifiable, Hashable, Sendable {
    public let id: UID
    public let email: String
    public let createdAt: Date
    public let expiresAt: Date

    /// "Sent Mar 1, 2026 · Expires Mar 31, 2026".
    public var dates: String { Self.dates(createdAt, expiresAt) }

    static func dates(_ created: Date, _ expires: Date) -> String {
        "Sent \(created.formatted(date: .abbreviated, time: .omitted))"
            + " · Expires \(expires.formatted(date: .abbreviated, time: .omitted))"
    }
}

/// An offer to the active adult of another household's profile, for their own household.
public struct ReceivedProfileOffer: Identifiable, Hashable, Sendable {
    public let id: UID
    public let profile: FriendCard
    public let fromName: String
    public var text: String { "\(fromName) offers to share \(profile.name) with your household" }
}

/// An offer of one of the household's profiles as it was sent, the same whatever became of it.
public struct SentProfileOffer: Identifiable, Hashable, Sendable {
    public let id: UID
    public let email: String
    public let profileName: String
    public let createdAt: Date
    public let expiresAt: Date

    /// "Robin · Sent Mar 1, 2026 · Expires Mar 31, 2026".
    public var dates: String { "\(profileName) · " + SentFriendRequest.dates(createdAt, expiresAt) }
}

/// The active adult's Friends and profile offers, from the replica.
/// Accepting is made on the server at once, as it does not replay; the
/// rest is queued, and a send is too when the server cannot be reached. A
/// kid has none of it; an adult only visiting sends no offer and sees
/// none sent.
@MainActor
@Observable
public final class FriendsModel {
    public enum SendError: Error, LocalizedError {
        case invalidEmail, tooMany, tooManyOffers

        public var errorDescription: String? {
            switch self {
            case .invalidEmail: FriendsText.invalidEmail
            case .tooMany: FriendsText.tooMany
            case .tooManyOffers: FriendsText.tooManyOffers
            }
        }
    }

    public private(set) var lists = FriendLists()
    /// A line to show for a while, as after a send.
    public private(set) var notice: String?
    public private(set) var error: String?
    /// Requests and offers the server said cannot be accepted, or were, until the replica drops them.
    private var gone: Set<UID> = []
    private let app: AppModel

    public init(app: AppModel) { self.app = app }

    /// Whether Friends shows at all: only for an adult.
    public var offered: Bool { me != nil }
    public var received: [ReceivedFriendRequest] { lists.received.filter { !gone.contains($0.id) } }
    public var sent: [SentFriendRequest] { lists.sent }
    public var friends: [FriendCard] { lists.friends }
    public var offers: [ReceivedProfileOffer] { lists.offers.filter { !gone.contains($0.id) } }
    public var offersSent: [SentProfileOffer] { manages ? lists.offersSent : [] }
    /// The offers Household shows: none while the adult only visits.
    public var householdOffers: [ReceivedProfileOffer] { manages ? offers : [] }
    /// Requests waiting on the adult; offers wait in Household.
    public var waiting: Int { received.count }
    /// The profiles the adult may offer: kids, themself, and adults whose own household this is.
    public var shareable: [Account] { manages ? app.profiles.filter { $0.kind == .kid || $0.present != true } : [] }

    private var me: UID? { app.serverActiveProfile.flatMap { $0.kind == .adult ? $0.id : nil } }
    private var manages: Bool { me != nil && !app.visiting }

    public func load() async {
        guard let me, let replica = app.sync?.replica else {
            lists = FriendLists()
            return
        }
        let now = Date()
        lists = (try? await replica.read { try FriendLists.read($0, for: me, at: now) }) ?? FriendLists()
    }

    /// Says `FriendsText.sent` on every send taken, and when the adult's own
    /// live request to the email stands, which is sent nothing. Throws the
    /// line to show under the field.
    public func send(_ email: String) async throws {
        guard let me else { return }
        try await send(
            email, notice: FriendsText.sent,
            standing: (
                "SELECT EXISTS (SELECT 1 FROM friend_request WHERE from_id = ? AND email = ? AND expires_at > ?)", me
            ),
            post: post, queue: { try await $0.sendFriendRequest(.new(), to: $1, as: me) })
    }

    /// Offers `profile` as `send` sends a request, saying `FriendsText.offerSent`; a
    /// live offer of it to the email stands for the household's whoever sent it.
    public func offer(_ profile: Account, to email: String) async throws {
        guard let me, manages else { return }
        try await send(
            email, notice: FriendsText.offerSent,
            standing: (
                "SELECT EXISTS (SELECT 1 FROM profile_offer WHERE profile_id = ? AND email = ? AND expires_at > ?)",
                profile.id
            ), post: { try await self.postOffer(profile.id, $0) },
            queue: { try await $0.sendProfileOffer(.new(), of: profile.id, to: $1, as: me) })
    }

    /// `standing` finds a live one from its owner, then the email and now.
    private func send(
        _ email: String, notice: String, standing: (sql: String, owner: UID), post: (String) async throws -> Void,
        queue: (ActionQueue, String) async throws -> Void
    ) async throws {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FriendsText.isEmail(email) else { throw SendError.invalidEmail }
        guard let sync = app.sync else { return }
        let now = ActionQueue.ms(Date())
        let stands = try? await sync.replica.read {
            try Bool.fetchOne($0, sql: standing.sql, arguments: [standing.owner, email, now])
        }
        if stands != true {
            do {
                try await post(email)
                try? await sync.engine.catchUp()
            } catch AppError.unreachable {
                try await queue(sync.queue, email)
            }
        }
        self.notice = notice
        await load()
    }

    /// A client id in use is the only conflict, so one more under a new id
    /// is taken whatever it answers.
    private func post(_ email: String) async throws {
        let client = try app.signedInClient()
        for retry in [false, true] {
            do {
                _ = try await client.sendFriendRequest(body: .json(.init(id: .new(), email: email))).accepted
                return
            } catch {
                switch APIError.from(error)?.code {
                case .conflict: if retry { return }
                case .badRequest: throw SendError.invalidEmail
                case .tooManyRequests: throw SendError.tooMany
                default: throw AppError.from(error, unauthorized: .signedOut)
                }
            }
        }
    }

    private func postOffer(_ profile: UID, _ email: String) async throws {
        do {
            _ = try await app.signedInClient().sendProfileOffer(
                body: .json(.init(id: .new(), profileId: profile, email: email))
            ).accepted
        } catch {
            switch APIError.from(error)?.code {
            case .badRequest: throw SendError.invalidEmail
            case .tooManyRequests: throw SendError.tooManyOffers
            default: throw AppError.from(error, unauthorized: .signedOut)
            }
        }
    }

    /// Online only. A request the server no longer lists goes silently; one
    /// whose sender can no longer be a friend says so.
    public func accept(_ request: ReceivedFriendRequest) async {
        await accept(request.id, noLongerAdded: FriendsText.noLongerAdded) {
            _ = try await $0.acceptFriendRequest(path: .init(requestId: request.id)).noContent
        }
    }

    /// As a request is accepted; one whose profile can no longer be added says so.
    public func accept(_ offer: ReceivedProfileOffer) async {
        await accept(offer.id, noLongerAdded: FriendsText.profileNoLongerAdded(offer.profile.name)) {
            _ = try await $0.acceptProfileOffer(path: .init(offerId: offer.id)).noContent
        }
    }

    private func accept(_ id: UID, noLongerAdded: String, call: (Client) async throws -> Void) async {
        do {
            try await call(app.signedInClient())
            gone.insert(id)
            error = nil
            try? await app.sync?.engine.catchUp()
        } catch {
            switch APIError.from(error)?.code {
            case .notFound:
                gone.insert(id)
                self.error = nil
            case .conflict:
                gone.insert(id)
                notice = noLongerAdded
                self.error = nil
            default: self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
            }
        }
        await load()
    }

    public func decline(_ request: ReceivedFriendRequest) async {
        await queued { try await $0.declineFriendRequest(request.id, as: $1) }
    }

    public func withdraw(_ request: SentFriendRequest) async {
        await queued { try await $0.withdrawFriendRequest(request.id, as: $1) }
    }

    public func decline(_ offer: ReceivedProfileOffer) async {
        await queued { try await $0.declineProfileOffer(offer.id, as: $1) }
    }

    public func withdraw(_ offer: SentProfileOffer) async {
        await queued { try await $0.withdrawProfileOffer(offer.id, as: $1) }
    }

    public func remove(_ friend: FriendCard) async {
        await queued { try await $0.deleteFriend(friend.id, as: $1) }
    }

    private func queued(_ action: (ActionQueue, UID) async throws -> Void) async {
        guard let me, let queue = app.sync?.queue else { return }
        do {
            try await action(queue, me)
            error = nil
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
        await load()
    }
}
