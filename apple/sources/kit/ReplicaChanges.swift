import Foundation
import GRDB
import RabbitEarsAPI

extension Replica {
    /// The replica's tables by the group a change to them names; a table
    /// may be in more than one, and one in none moves no group.
    static let groups: [Group: [String]] = [
        .library: [
            "library", "item", "item_metadata", "item_genre", "genre", "person", "credit", "item_keyword", "edition",
            "edition_file", "media_file", "track", "chapter", "occasion", "occasion_keyword", "occasion_item",
            "occasion_exclusion", "occasion_phrase", "server_info", "collection", "collection_movie", "account_allow",
            "holiday", "holiday_date", "holiday_color", "smart_list",
        ],
        .watched: ["watch_state", "playlist_progress", "collection_progress"],
        .playlists: [
            "playlist", "playlist_entry", "playlist_share", "playlist_household_share", "cover", "smart_list",
        ],
        .stations: ["station", "station_day", "station_time", "station_program", "station_loop", "cover"],
        .household: [
            "household", "account", "account_card", "household_member", "adult_link", "profile_offer", "friendship",
            "friend_request", "friend_request_in", "friend_request_decline", "profile_offer_in",
            "profile_offer_decline", "home_row",
        ],
        .favorites: ["favorite", "favorite_playlist", "favorite_collection"],
    ]

    /// A row's primary key as the replica stores it, its parts in key order:
    /// an id as its 16 bytes, so a key a page writes and one an action
    /// touches compare equal.
    public typealias Key = [DatabaseValue]

    /// How much of a group one commit changed.
    public enum Scope: Sendable, Equatable {
        /// Everything, as on a new replica or another profile shown.
        case all
        /// These rows by table and whole primary key, deleted ones among them.
        case rows([String: Set<Key>])
    }

    /// What one commit changed in one group.
    public struct Change: Sendable, Equatable {
        public let group: Group
        public let scope: Scope

        public init(group: Group, scope: Scope) {
            (self.group, self.scope) = (group, scope)
        }
    }

    /// What a write changed, which every writer answers with; `changes`
    /// carries it once the write commits, and nothing of it on rollback.
    public struct Changes: Sendable, Equatable {
        private(set) var rows: [String: Set<Key>] = [:]
        private(set) var whole: Set<Group> = []

        /// A write to no table a group names, as one to the queue alone.
        public static let none = Changes()

        static let everything = Changes(whole: Set(Group.allCases))

        static func whole(_ group: Group) -> Changes { Changes(whole: [group]) }

        mutating func insert(_ key: Key, in table: String) { rows[table, default: []].insert(key) }

        /// A change for each group it names, in `Group` order; none for a write that changed nothing.
        var perGroup: [Change] {
            Group.allCases.compactMap { group in
                if whole.contains(group) { return Change(group: group, scope: .all) }
                let tables = Replica.groups[group] ?? []
                let named = rows.filter { tables.contains($0.key) && !$0.value.isEmpty }
                return named.isEmpty ? nil : Change(group: group, scope: .rows(named))
            }
        }
    }
}

extension Replica.Change {
    /// The watch states of these items of `profile`.
    public static func watched(_ items: [UID], of profile: UID) -> Self {
        .init(group: .watched, scope: .rows(["watch_state": Set(items.map { [profile, $0].map(\.databaseValue) })]))
    }

    /// The items whose watch state, and the playlists and collections whose
    /// place, a watch change names; nil for everything.
    public var ids: Set<UID>? {
        guard case .rows(let rows) = scope else { return nil }
        return Set(rows.values.flatMap { $0.compactMap(Self.second) })
    }

    /// The items whose watch state it names; nil for everything.
    public var watchStates: Set<UID>? {
        guard case .rows(let rows) = scope else { return nil }
        return Set((rows["watch_state"] ?? []).compactMap(Self.second))
    }

    /// The change as `profile` hears it: a watch-group key of another
    /// profile left out, and nil when none is left. With no profile active,
    /// no watch-group key is heard.
    func heard(by profile: UID?) -> Self? {
        guard group == .watched, case .rows(let rows) = scope else { return self }
        let own = profile?.databaseValue
        let kept = rows.mapValues { keys in keys.filter { own != nil && $0.first == own } }.filter { !$0.value.isEmpty }
        return kept.isEmpty ? nil : .init(group: group, scope: .rows(kept))
    }

    /// The id after the profile in a watch-group key: the item, playlist or collection.
    private static func second(_ key: Replica.Key) -> UID? {
        key.count > 1 ? UID.fromDatabaseValue(key[1]) : nil
    }
}
