import Foundation
import GRDB
import RabbitEarsAPI

/// The household's writes on rows that already exist: whom titles and
/// channels are for, and profile settings, each changed in the replica at
/// once and queued as the call that changes it on the server.
extension ActionQueue {
    /// Nil leaves a setting as it is, and an empty language blanks it.
    /// `account_card` mirrors the color; `homeRows` replaces the profile's
    /// home_row rows, numbered in order.
    func setProfilePreferences(
        _ id: UID, color: String?, hideKidsContent: Bool?, autoplay: Bool?, skipForward: SkipSeconds? = nil,
        skipBack: SkipSeconds? = nil, homeRows: [HomeRowSetting]? = nil, audioLanguage: String? = nil,
        subtitleLanguage: String? = nil, as profileId: UID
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
                            skipForwardSeconds: skipForward, skipBackSeconds: skipBack, homeRows: homeRows,
                            audioLanguage: audioLanguage, subtitleLanguage: subtitleLanguage)))
            },
            apply: { db, _ in
                try db.execute(
                    sql: """
                        UPDATE account SET color = COALESCE(?, color),
                            hide_kids_content = COALESCE(?, hide_kids_content), no_autoplay = COALESCE(?, no_autoplay),
                            skip_forward_seconds = COALESCE(?, skip_forward_seconds),
                            skip_back_seconds = COALESCE(?, skip_back_seconds),
                            audio_language = CASE WHEN ?7 IS NULL THEN audio_language ELSE NULLIF(?7, '') END,
                            subtitle_language = CASE WHEN ?8 IS NULL THEN subtitle_language ELSE NULLIF(?8, '') END
                        WHERE id = ?6
                        """,
                    arguments: [
                        color, hideKidsContent, autoplay.map { !$0 }, skipForward?.rawValue, skipBack?.rawValue, id,
                        audioLanguage, subtitleLanguage,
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

    /// Who a movie, show or channel is for, nil to clear the mark: a movie
    /// or show then goes by its rating and a channel is for adults. Its
    /// seasons, episodes and videos follow it through the replica's views.
    public func setAudience(_ audience: Audience?, for itemId: UID, as profileId: UID) async throws {
        try await act(
            as: profileId, touching: [.row("item", itemId)],
            call: { client, _ in
                if let audience {
                    _ = try await client.setAudience(
                        path: .init(itemId: itemId), body: .json(.init(audience: audience)))
                } else {
                    _ = try await client.clearAudience(path: .init(itemId: itemId))
                }
            },
            apply: { db, _ in try Self.setAudience(audience, [itemId], db) })
    }

    /// Movies, shows and channels, one action per batch of items the call takes.
    public func setAudiences(_ audience: Audience, for itemIds: [UID], as profileId: UID) async throws {
        for start in stride(from: 0, to: itemIds.count, by: Self.itemsLimit) {
            let ids = Array(itemIds[start..<min(start + Self.itemsLimit, itemIds.count)])
            try await act(
                as: profileId, touching: try ids.map { try .row("item", $0) },
                call: { client, _ in
                    _ = try await client.setAudiences(body: .json(.init(itemIds: ids, audience: audience)))
                },
                apply: { db, _ in try Self.setAudience(audience, ids, db) })
        }
    }

    private static func setAudience(_ value: Audience?, _ ids: [UID], _ db: Database) throws {
        // shown_audience is what the server's projection will say; until then a cleared mark falls back to the rating.
        try db.execute(
            literal: """
                UPDATE item SET audience = \(value?.rawValue), shown_audience = COALESCE(\(value?.rawValue),
                    CASE kind WHEN 'channel' THEN 'adults' ELSE (
                        SELECT CASE WHEN s.content_rating IN ('G', 'TV-Y', 'TV-Y7', 'TV-G') THEN 'kids'
                            WHEN s.content_rating IN ('PG', 'PG-13', 'TV-PG', 'TV-14') THEN 'everyone'
                            ELSE 'adults' END FROM item_shown s WHERE s.item_id = item.id) END)
                WHERE id IN \(ids)
                """)
    }
}
