import Foundation
import GRDB
import RabbitEarsAPI

@testable import RabbitEarsKit

/// The rows a download harness placed in its replica for its resolves: by
/// key, as `item/10`, the target over the titles it stands for, an item key
/// naming a title itself standing for that title. A row a test wrote itself
/// is left as it wrote it.
struct PlacedRows {
    private struct Title {
        let id: UID
        let kind: String
        let library: UID
    }

    private var items: [UID] = []
    private(set) var playlists: [UID] = []
    private var collections: [UID] = []

    /// Takes away what `old` placed, then places what `resolves` names.
    static func replacing(_ old: PlacedRows, with resolves: [String: [String]], _ db: Database) throws -> PlacedRows {
        try old.remove(db)
        var placed = PlacedRows()
        for (key, json) in resolves.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "/")
            guard parts.count == 2, let id = UID(String(parts[1])) else { continue }
            let titles = json.compactMap(title)
            switch parts[0] {
            case "item" where titles.map(\.id) == [id]: try placed.item(id, titles[0].kind, titles[0].library, db)
            case "item": try placed.container(id, titles, db)
            case "playlist": try placed.playlist(id, titles, db)
            case "collection": try placed.collection(id, titles, db)
            default: continue
            }
        }
        return placed
    }

    private static func title(_ json: String) -> Title? {
        guard let title = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
            let id = (title["itemId"] as? String).flatMap(UID.init), let kind = title["kind"] as? String,
            let library = (title["libraryId"] as? String).flatMap(UID.init)
        else { return nil }
        return Title(id: id, kind: kind, library: library)
    }

    private func remove(_ db: Database) throws {
        for id in items { try db.execute(sql: "DELETE FROM item WHERE id = ?", arguments: [id]) }
        for id in playlists {
            try db.execute(sql: "DELETE FROM \(ReplicaPeople.stored("playlist")) WHERE id = ?", arguments: [id])
            try db.execute(
                sql: "DELETE FROM \(ReplicaPeople.stored("playlist_entry")) WHERE playlist_id = ?", arguments: [id])
        }
        for id in collections {
            try db.execute(sql: "DELETE FROM collection WHERE id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM collection_movie WHERE collection_id = ?", arguments: [id])
        }
    }

    private mutating func item(_ id: UID, _ kind: String, _ library: UID, parent: UID? = nil, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR IGNORE INTO item(id, library_id, parent_id, kind, parsed_title, added_at)
                VALUES (?, ?, ?, ?, ?, 0)
                """, arguments: [id, library, parent, kind, "\(kind) \(id)"])
        if db.changesCount > 0 { items.append(id) }
    }

    private mutating func container(_ id: UID, _ titles: [Title], _ db: Database) throws {
        let kinds = ["episode": "show", "song": "album", "video": "channel", "movie": "show"]
        try item(id, kinds[titles.first?.kind ?? "episode"] ?? "show", 1, db)
        for title in titles { try item(title.id, title.kind, title.library, parent: id, db) }
    }

    /// Profile 1's until a harness download asks for it as another.
    private mutating func playlist(_ id: UID, _ titles: [Title], _ db: Database) throws {
        try db.execute(
            sql: "INSERT OR IGNORE INTO \(ReplicaPeople.stored("playlist"))(id, account_id, owner_id, name, kind, "
                + "created_at, modified_at, station_owned) VALUES (?1, ?2, ?2, 'Mix', 'movies', 0, 0, 0)",
            arguments: [id, UID.n(1)])
        guard db.changesCount > 0 else { return }
        playlists.append(id)
        for (index, title) in titles.enumerated() {
            try item(title.id, title.kind, title.library, db)
            try db.execute(
                sql: "INSERT INTO \(ReplicaPeople.stored("playlist_entry"))(id, playlist_id, item_id, rank, added_at, "
                    + "created_at, modified_at) VALUES (?, ?, ?, ?, 0, 0, 0)",
                arguments: [UID.new(), id, title.id, "a\(index)"])
        }
    }

    /// Its movies dated in order, so they play as listed.
    private mutating func collection(_ id: UID, _ titles: [Title], _ db: Database) throws {
        try db.execute(
            sql: "INSERT OR IGNORE INTO collection(id, tmdb_id, name, created_at, modified_at) "
                + "VALUES (?, ?, 'Picks', 0, 0)", arguments: [id, Int64.random(in: 1...Int64.max)])
        guard db.changesCount > 0 else { return }
        collections.append(id)
        for (index, title) in titles.enumerated() {
            try item(title.id, title.kind, title.library, db)
            try db.execute(
                sql: "UPDATE item SET parsed_year = ? WHERE id = ? AND parsed_year IS NULL",
                arguments: [2000 + index, title.id])
            try db.execute(
                sql: "INSERT INTO collection_movie(collection_id, item_id) VALUES (?, ?)", arguments: [id, title.id])
        }
    }
}
