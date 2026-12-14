import Foundation
import GRDB
import Observation
import RabbitEarsAPI

public typealias PlaylistShare = Components.Schemas.PlaylistShare
public typealias PlaylistShareAccess = Components.Schemas.PlaylistShareAccess
public typealias ShareCandidate = Components.Schemas.ShareCandidate
public typealias ShareHousehold = Components.Schemas.ShareHousehold
public typealias PlaylistHouseholdShare = Components.Schemas.PlaylistHouseholdShare

extension Playlist {
    /// Only the owner renames, deletes or shares it.
    public var isOwned: Bool { access == .owner }
    /// Whether the profile adds, removes and reorders its entries; a smart one's follow its rules.
    public var isEditable: Bool { (access == .owner || access == .write) && smart != true }
    /// `Shared by Ann` for a playlist shared with the profile.
    public var sharedBy: String? { ownerName.map { "Shared by \($0)" } }
    /// Whether its artwork carries the Shared badge; a copy kept without the flag is not shared.
    public var isShared: Bool { shared ?? false }
    /// Whether its tiles and rows carry the Smart mark.
    public var marksSmart: Bool { smart == true }
}

extension PlaylistShareAccess {
    public var label: String {
        switch self {
        case .read: "Can view"
        case .write: "Can edit"
        case .unknown: ""
        }
    }
}

extension PlaylistShareAccess? {
    public var label: String { map(\.label) ?? "Not shared" }
}

extension ShareHousehold {
    public var profilesLabel: String { Format.count(profiles, "profile") }
}

/// A profile the owner may share with, or already does.
public struct ShareProfile: Identifiable, Hashable, Sendable {
    public let id: UID
    public let name: String
    /// Its household when the owner is in more than one, and Kid for a kid.
    public let subtitle: String?
    /// The accesses it may have; a kid only views.
    public let choices: [PlaylistShareAccess]
    /// Its color as 0xRRGGBB, for its initial's circle; nil when the server sent none.
    public let rgb: UInt32?
    let avatarUrl: String?
    public var face: PersonFace {
        PersonFace(
            id: id, name: name, rgb: rgb ?? ProfilePalette.placeholder(id), asksServer: avatarUrl != nil,
            avatarUrl: avatarUrl)
    }

    init(
        id: UID, name: String, kind: Components.Schemas.AccountKind, color: String?, household: String?,
        avatarUrl: String?
    ) {
        self.avatarUrl = avatarUrl
        self.id = id
        self.name = name
        rgb = color.flatMap(ProfilePalette.rgb)
        let parts = [household, kind == .kid ? "Kid" : nil].compactMap(\.self)
        subtitle = parts.isEmpty ? nil : parts.joined(separator: " · ")
        // Only an adult may be given edit; a kind this client does not know is offered view alone.
        choices = kind == .adult ? PlaylistShareAccess.allCases : [.read]
    }
}

/// The owner's view of whom one playlist is shared with, households and
/// profiles, from the replica, and everyone else it can go to, from the
/// server. Each change is queued and shows here at once.
@MainActor
@Observable
public final class PlaylistSharesModel {
    public private(set) var households: [ShareHousehold] = []
    public private(set) var householdShares: [PlaylistHouseholdShare] = []
    public private(set) var shares: [PlaylistShare] = []
    public private(set) var candidates: [ShareCandidate] = []
    public private(set) var error: String?
    public let client: Client
    public let replica: Replica
    public let queue: ActionQueue
    public let profileId: UID
    public let playlistId: UID

    public init(client: Client, replica: Replica, queue: ActionQueue, profileId: UID, playlistId: UID) {
        self.client = client
        self.replica = replica
        self.queue = queue
        self.profileId = profileId
        self.playlistId = playlistId
    }

    /// The candidates, then anyone it is shared with who is no longer one.
    public var profiles: [ShareProfile] {
        let named = households.count > 1 ? households : []
        let household = { (id: UID?) in named.first { $0.id == id }?.name }
        let listed = candidates.map {
            ShareProfile(
                id: $0.profileId, name: $0.name, kind: $0.kind, color: $0.color, household: household($0.householdId),
                avatarUrl: $0.avatarUrl)
        }
        let others = shares.filter { share in !candidates.contains { $0.profileId == share.profileId } }
        return listed
            + others.map {
                ShareProfile(
                    id: $0.profileId, name: $0.name, kind: $0.kind, color: $0.color,
                    household: household($0.householdId), avatarUrl: $0.avatarUrl)
            }
    }

    public func access(_ household: ShareHousehold) -> PlaylistShareAccess? {
        householdShares.first { $0.householdId == household.id }?.access
    }

    public func access(_ profile: ShareProfile) -> PlaylistShareAccess? {
        shares.first { $0.profileId == profile.id }?.access
    }

    /// The shares first, so they show even when the server cannot say who else the playlist can go to.
    public func load() async {
        await write {
            (householdShares, shares) = try await replica.read { [profileId, playlistId] db in
                (
                    try Self.householdShares(of: playlistId, owner: profileId, db),
                    try Self.shares(of: playlistId, owner: profileId, db)
                )
            }
            households = try await client.listShareHouseholds(path: .init(profileId: profileId)).ok.body.json.items
            candidates = try await allPages { offset in
                let page = try await self.client.listShareCandidates(
                    path: .init(profileId: self.profileId), query: .init(limit: 200, offset: offset)
                ).ok.body.json
                return (page.items, page.nextOffset)
            }
        }
    }

    private nonisolated static func householdShares(
        of id: UID, owner: UID, _ db: Database
    ) throws -> [PlaylistHouseholdShare] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT s.household_id, h.name, s.access, s.created_at FROM playlist_household_share s
                JOIN household h ON h.id = s.household_id
                WHERE s.playlist_id = ?1 AND \(ReplicaRows.seesHousehold("?2", "h.id"))
                ORDER BY h.name COLLATE NOCASE, h.id
                """, arguments: [id, owner]
        ).compactMap { row in
            PlaylistShareAccess(rawValue: row["access"]).map {
                .init(
                    playlistId: id, householdId: row["household_id"], name: row["name"], access: $0,
                    createdAt: ReplicaRows.instant(row["created_at"]))
            }
        }
    }

    /// Each profile's household is the server's label: one it shares with
    /// the owner, the owner's own first, else its own.
    private nonisolated static func shares(of playlist: UID, owner: UID, _ db: Database) throws -> [PlaylistShare] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT s.account_id, c.name, c.kind, c.color, s.access, s.created_at,
                    COALESCE((SELECT m.household_id FROM membership m
                        JOIN membership mine ON mine.household_id = m.household_id AND mine.account_id = ?2
                        JOIN household mh ON mh.id = m.household_id
                        WHERE m.account_id = c.id
                        ORDER BY m.household_id IS NOT (SELECT household_id FROM account WHERE id = ?2),
                            mh.created_at, m.household_id LIMIT 1), c.household_id) AS household_id
                FROM playlist_share s JOIN account_card c ON c.id = s.account_id
                WHERE s.playlist_id = ?1 AND \(ReplicaRows.sees("?2", "c.id")) ORDER BY c.name COLLATE NOCASE, c.id
                """, arguments: [playlist, owner]
        ).compactMap { row in
            let id: UID = row["account_id"]
            guard let access = PlaylistShareAccess(rawValue: row["access"]),
                let kind = Components.Schemas.AccountKind(rawValue: row["kind"])
            else { return nil }
            let color = (row["color"] as String?).flatMap { $0.isEmpty ? nil : $0 } ?? ProfilePalette.color(for: id)
            return .init(
                playlistId: playlist, profileId: id, name: row["name"], kind: kind, access: access,
                createdAt: ReplicaRows.instant(row["created_at"]), color: color, householdId: row["household_id"])
        }
    }

    /// Creates, replaces or deletes the household's share; nil is Not shared.
    public func set(_ household: ShareHousehold, to access: PlaylistShareAccess?) async {
        await write {
            try await queue.share(
                as: profileId, playlistId, withHousehold: household.id, from: self.access(household), to: access)
            householdShares.removeAll { $0.householdId == household.id }
            if let access {
                householdShares.append(
                    .init(
                        playlistId: playlistId, householdId: household.id, name: household.name, access: access,
                        createdAt: .now))
            }
        }
    }

    /// Creates, replaces or deletes the profile's share; nil is Not shared.
    public func set(_ profile: ShareProfile, to access: PlaylistShareAccess?) async {
        await write {
            let old = shares.first { $0.profileId == profile.id }
            try await queue.share(as: profileId, playlistId, with: profile.id, from: old?.access, to: access)
            shares.removeAll { $0.profileId == profile.id }
            guard let access else { return }
            if var old {
                old.access = access
                shares.append(old)
            } else if let candidate = candidates.first(where: { $0.profileId == profile.id }) {
                shares.append(
                    .init(
                        playlistId: playlistId, profileId: profile.id, name: candidate.name, kind: candidate.kind,
                        access: access, createdAt: .now, color: candidate.color, householdId: candidate.householdId))
            }
        }
    }

    @discardableResult
    private func write(_ body: () async throws -> Void) async -> Bool {
        do {
            try await body()
            error = nil
            return true
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
            return false
        }
    }
}
