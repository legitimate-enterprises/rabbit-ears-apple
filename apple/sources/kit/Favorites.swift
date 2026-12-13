import Foundation
import GRDB
import Observation
import RabbitEarsAPI

public typealias FavoriteKind = Components.Schemas.FavoriteKind

/// The active profile's stars, read once and observed, so a star or a menu
/// shows its state without a read per title. Loaded again on each commit
/// to the replica's favorites.
@MainActor
@Observable
public final class Favorites {
    /// Each starred title the profile may open, by id, with its kind.
    private var starred: [UID: FavoriteKind] = [:]

    public init() {}

    public func contains(_ id: UID) -> Bool { starred[id] != nil }

    public var ids: Set<UID> { Set(starred.keys) }

    /// Replaces what is known with `profile`'s stars on what it may open, as
    /// a kids' title reached under Hide kids' content; a replica that cannot
    /// be read holds none.
    public func load(profile: UID, replica: Replica) async {
        let rows = try? await replica.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT f.item_id, i.kind FROM favorite f JOIN item i ON i.id = f.item_id
                    WHERE f.account_id = ?1
                        AND f.item_id IN (SELECT item_id FROM profile_item_open WHERE account_id = ?1)
                    UNION ALL SELECT playlist_id, 'playlist' FROM favorite_playlist WHERE account_id = ?1
                    UNION ALL SELECT collection_id, 'collection' FROM favorite_collection WHERE account_id = ?1
                    """, arguments: [profile]
            ).compactMap { row in FavoriteKind(rawValue: row["kind"]).map { (row["item_id"] as UID, $0) } }
        }
        starred = Dictionary(rows ?? [], uniquingKeysWith: { first, _ in first })
    }
}

extension AppModel {
    /// The active profile's stars, from the replica.
    public func loadFavorites() async {
        guard let replica = sync?.replica, let profile = activeProfile?.id else { return }
        await favorites.load(profile: profile, replica: replica)
    }

    /// Stars or unstars a title for the active profile, here at once and on
    /// the server when it is reached; a failure is told as a notice.
    public func setFavorite(_ on: Bool, _ id: UID) async {
        guard let sync, let profile = activeProfile?.id else { return }
        do {
            if on {
                try await sync.queue.putFavorite(item: id, as: profile)
            } else {
                try await sync.queue.deleteFavorite(item: id, as: profile)
            }
        } catch {
            live.say(AppError.from(error, unauthorized: .signedOut).localizedDescription)
        }
        await loadFavorites()
    }

}
