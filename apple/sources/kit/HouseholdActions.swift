import Foundation
import GRDB
import RabbitEarsAPI

/// The household's writes on rows that already exist: kids' content and
/// profile settings, each changed in the replica at once and queued as the
/// call that changes it on the server.
extension ActionQueue {
    /// Nil leaves a setting as it is. `account_card` mirrors the color;
    /// `homeRows` replaces the profile's home_row rows, numbered in order.
    func setProfilePreferences(
        _ id: UID, color: String?, hideKidsContent: Bool?, autoplay: Bool?, skipForward: SkipSeconds? = nil,
        skipBack: SkipSeconds? = nil, homeRows: [HomeRowSetting]? = nil, as profileId: UID
    ) async throws {
        var touched = [try Components.Schemas.SyncTouched.row("account", id)]
        if color != nil { touched.append(try .row("account_card", id)) }
        for row in homeRows ?? [] {
            touched.append(
                .init(
                    table: "home_row",
                    key: [try .init(unvalidatedValue: id.description), try .init(unvalidatedValue: row.kind.rawValue)]))
        }
        try await act(
            as: profileId, touching: touched,
            call: { client, _ in
                _ = try await client.setProfilePreferences(
                    path: .init(profileId: id),
                    body: .json(
                        .init(
                            color: color, hideKidsContent: hideKidsContent, autoplay: autoplay,
                            skipForwardSeconds: skipForward, skipBackSeconds: skipBack, homeRows: homeRows)))
            },
            apply: { db, _ in
                try db.execute(
                    sql: """
                        UPDATE account SET color = COALESCE(?, color),
                            hide_kids_content = COALESCE(?, hide_kids_content), no_autoplay = COALESCE(?, no_autoplay),
                            skip_forward_seconds = COALESCE(?, skip_forward_seconds),
                            skip_back_seconds = COALESCE(?, skip_back_seconds)
                        WHERE id = ?
                        """,
                    arguments: [
                        color, hideKidsContent, autoplay.map { !$0 }, skipForward?.rawValue, skipBack?.rawValue, id,
                    ])
                if let homeRows {
                    try db.execute(sql: "DELETE FROM home_row WHERE account_id = ?", arguments: [id])
                    for (position, row) in homeRows.enumerated() {
                        try db.execute(
                            sql: "INSERT INTO home_row(account_id, kind, position, enabled) VALUES (?, ?, ?, ?)",
                            arguments: [id, row.kind.rawValue, position, row.enabled])
                    }
                }
                guard let color else { return }
                try db.execute(sql: "UPDATE account_card SET color = ? WHERE id = ?", arguments: [color, id])
            })
    }

    /// A movie's or show's own override, nil to leave it to the rating;
    /// its seasons and episodes follow it through the replica's views.
    public func setKidsContent(_ kidsContent: Bool?, for itemId: UID, as profileId: UID) async throws {
        try await act(
            as: profileId, touching: [.row("item", itemId)],
            call: { client, _ in
                if let kidsContent {
                    _ = try await client.setKidsContent(
                        path: .init(itemId: itemId), body: .json(.init(kidsContent: kidsContent)))
                } else {
                    _ = try await client.clearKidsContent(path: .init(itemId: itemId))
                }
            },
            apply: { db, _ in try Self.setKids(kidsContent, [itemId], db) })
    }

    /// Movies, shows and channels, one action per batch of items the call takes.
    public func setKidsContents(_ kidsContent: Bool, for itemIds: [UID], as profileId: UID) async throws {
        for start in stride(from: 0, to: itemIds.count, by: Self.itemsLimit) {
            let ids = Array(itemIds[start..<min(start + Self.itemsLimit, itemIds.count)])
            try await act(
                as: profileId, touching: try ids.map { try .row("item", $0) },
                call: { client, _ in
                    _ = try await client.setKidsContents(body: .json(.init(itemIds: ids, kidsContent: kidsContent)))
                },
                apply: { db, _ in try Self.setKids(kidsContent, ids, db) })
        }
    }

    public func setYouTubeChannelForKids(_ forKids: Bool, channel id: UID, as profileId: UID) async throws {
        try await act(
            as: profileId, touching: [.row("item", id)],
            call: { client, _ in
                _ = try await client.setYouTubeChannelForKids(
                    path: .init(channelId: id), body: .json(.init(forKids: forKids)))
            },
            apply: { db, _ in try Self.setKids(forKids, [id], db) })
    }

    private static func setKids(_ value: Bool?, _ ids: [UID], _ db: Database) throws {
        try db.execute(literal: "UPDATE item SET kids_content = \(value) WHERE id IN \(ids)")
    }
}
