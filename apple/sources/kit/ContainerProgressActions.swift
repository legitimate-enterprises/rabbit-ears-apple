import Foundation
import GRDB
import RabbitEarsAPI

/// Moves of a place, each applied to the replica's anchor as the server
/// stores it and queued for replay with the action's instant; a move over an
/// anchor that changed later is dropped, as on the server.
extension ActionQueue {
    /// putPlaylistProgress or putCollectionProgress. `landing` is the row a skip moves to, nil past the last.
    func moveProgress(
        _ container: ProgressContainer, to index: Int, itemId: UID, restart: Bool = false, skip: Bool = false,
        landing: (Int, UID)? = nil, as profileId: UID
    ) async throws {
        let (seq, item): (Int, UID?) = skip ? (landing?.0 ?? index + 1, landing?.1) : (index, itemId)
        try await act(
            as: profileId, touching: [try .row(container.table, profileId, container.id)],
            call: { client, at in
                let body = Components.Schemas.ContainerProgressInput(
                    index: index, itemId: itemId, restart: restart, skip: skip, at: at)
                switch container {
                case .playlist(let id):
                    _ = try await client.putPlaylistProgress(
                        path: .init(profileId: profileId, playlistId: id), body: .json(body)
                    ).ok
                case .collection(let id):
                    _ = try await client.putCollectionProgress(
                        path: .init(profileId: profileId, collectionId: id), body: .json(body)
                    ).ok
                }
            },
            apply: { db, at in
                let ms = Self.ms(at)
                let stored = try Row.fetchOne(
                    db,
                    sql: """
                        SELECT seq, started_at, changed_at FROM \(container.table)
                        WHERE account_id = ? AND \(container.column) = ?
                        """, arguments: [profileId, container.id])
                if let stored, (stored["changed_at"] as Int64) > ms { return }
                let newRun = restart || stored == nil
                try db.execute(
                    sql: """
                        INSERT OR REPLACE INTO \(container.table)
                            (account_id, \(container.column), item_id, seq, started_at, changed_at)
                        VALUES (?, ?, ?, ?, ?, ?)
                        """,
                    arguments: [
                        profileId, container.id, item, seq, newRun ? ms : stored?["started_at"] as Int64?, ms,
                    ])
            })
    }

    /// deletePlaylistProgress or deleteCollectionProgress.
    func clearProgress(_ container: ProgressContainer, as profileId: UID) async throws {
        try await act(
            as: profileId, touching: [try .row(container.table, profileId, container.id)],
            call: { client, at in
                switch container {
                case .playlist(let id):
                    _ = try await client.deletePlaylistProgress(
                        path: .init(profileId: profileId, playlistId: id), query: .init(at: at)
                    ).noContent
                case .collection(let id):
                    _ = try await client.deleteCollectionProgress(
                        path: .init(profileId: profileId, collectionId: id), query: .init(at: at)
                    ).noContent
                }
            },
            apply: { db, at in
                try db.execute(
                    sql: "DELETE FROM \(container.table) WHERE account_id = ? AND \(container.column) = ? "
                        + "AND changed_at <= ?", arguments: [profileId, container.id, Self.ms(at)])
            })
    }
}
