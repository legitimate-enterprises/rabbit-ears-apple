import Foundation
import GRDB
import RabbitEarsAPI

/// Stars, each applied to the replica as the server's favorite repository
/// stores it and queued for replay with the action's instant.
extension ActionQueue {
    /// The table a star on `id` lands in: a playlist's, a collection's, else an item's.
    private func favoriteTable(_ id: UID) async throws -> (table: String, column: String) {
        try await replica.read { db in
            if try Bool.fetchOne(db, sql: "SELECT 1 FROM playlist WHERE id = ?", arguments: [id]) == true {
                return ("favorite_playlist", "playlist_id")
            }
            if try Bool.fetchOne(db, sql: "SELECT 1 FROM collection WHERE id = ?", arguments: [id]) == true {
                return ("favorite_collection", "collection_id")
            }
            return ("favorite", "item_id")
        }
    }

    /// putFavorite: a title, playlist or collection already starred keeps its first instant.
    func putFavorite(item: UID, as profileId: UID) async throws {
        let (table, column) = try await favoriteTable(item)
        try await act(
            as: profileId, touching: [.row(table, profileId, item)],
            call: { client, at in
                _ = try await client.putFavorite(path: .init(profileId: profileId, itemId: item), query: .init(at: at))
            },
            apply: { db, at in
                try db.execute(
                    sql: """
                        INSERT OR IGNORE INTO \(table) (account_id, \(column), created_at) VALUES (?, ?, ?)
                        """, arguments: [profileId, item, Self.ms(at)])
            })
    }

    /// deleteFavorite: a star made later than the action stays.
    func deleteFavorite(item: UID, as profileId: UID) async throws {
        let (table, column) = try await favoriteTable(item)
        try await act(
            as: profileId, touching: [.row(table, profileId, item)],
            call: { client, at in
                _ = try await client.deleteFavorite(
                    path: .init(profileId: profileId, itemId: item), query: .init(at: at))
            },
            apply: { db, at in
                try db.execute(
                    sql: "DELETE FROM \(table) WHERE account_id = ? AND \(column) = ? AND created_at <= ?",
                    arguments: [profileId, item, Self.ms(at)])
            })
    }
}
