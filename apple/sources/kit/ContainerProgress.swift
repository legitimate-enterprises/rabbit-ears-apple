import Foundation
import GRDB
import RabbitEarsAPI

public typealias PlaylistProgress = Components.Schemas.PlaylistProgress
public typealias CollectionProgress = Components.Schemas.CollectionProgress

/// A playlist or TMDB collection, whose place the profile keeps.
public enum ProgressContainer: Hashable, Sendable {
    case playlist(UID)
    case collection(UID)

    var table: String {
        switch self {
        case .playlist: "playlist_progress"
        case .collection: "collection_progress"
        }
    }

    var column: String {
        switch self {
        case .playlist: "playlist_id"
        case .collection: "collection_id"
        }
    }

    var id: UID {
        switch self {
        case .playlist(let id), .collection(let id): id
        }
    }
}

/// The profile's place in a playlist or collection, as the server derives it: the current row and its status.
public struct ContainerPlace: Hashable, Sendable {
    public enum Status: Hashable, Sendable { case resuming, next, complete }

    public let status: Status
    /// The current row of the play order, from 0; `count` when complete.
    public let index: Int
    public let count: Int
    public let itemId: UID?

    public init(status: Status, index: Int, count: Int, itemId: UID?) {
        (self.status, self.index, self.count, self.itemId) = (status, index, count, itemId)
    }

    /// Nil for a status this client does not know.
    public init?(_ progress: PlaylistProgress) {
        guard let status = Status(progress.status) else { return nil }
        self.init(status: status, index: progress.index, count: progress.count, itemId: progress.itemId)
    }

    /// Nil for a status this client does not know.
    public init?(_ progress: CollectionProgress) {
        guard let status = Status(progress.status) else { return nil }
        self.init(status: status, index: progress.index, count: progress.count, itemId: progress.itemId)
    }

    /// Being played and not finished: Play reads Resume, and More offers Start over, Skip to next and Clear progress.
    public var resumes: Bool { status != .complete && index < count }

    /// The row the current-row marker sits on; nil once complete.
    public var current: Int? { resumes ? index : nil }

    /// `4 of 27 in MCU Chronological`: Home's line, and the player's Up next card.
    public func line(in name: String) -> String { "\(index + 1) of \(count) in \(name)" }
}

extension ContainerPlace.Status {
    init?(_ status: Components.Schemas.ContainerProgressStatus) {
        switch status {
        case .resuming: self = .resuming
        case .next: self = .next
        case .complete: self = .complete
        case .unknown: return nil
        }
    }
}

/// A container's Play button: only ever Play or Resume, with the item it plays in a one-line span.
public struct ContainerPlay: Hashable, Sendable {
    public let resume: Bool
    /// `S4 E7 · Episode title` or `4 of 27 · Captain Marvel`; nil for albums, artists and channels.
    public let span: String?
    /// The row of the play order Play starts, for a playlist or collection.
    public let index: Int

    public var label: String { resume ? "Resume" : "Play" }

    /// A playlist or collection: from its place while it has one, else from its first row.
    public init(place: ContainerPlace?, titles: [String]) {
        let resume = place?.resumes == true
        let index = resume ? min(place?.index ?? 0, max(0, titles.count - 1)) : 0
        self.resume = resume && !titles.isEmpty
        self.index = index
        self.span = titles.indices.contains(index) ? "\(index + 1) of \(titles.count) · \(titles[index])" : nil
    }

    init(resume: Bool, span: String?) {
        (self.resume, self.span, self.index) = (resume, span, 0)
    }
}

extension Catalog {
    /// A show's or season's Play: the episode `resumeTarget` picks; Resume while it is partly watched.
    public func containerPlay(_ id: Item.ID) -> ContainerPlay? {
        guard let target = resumeTarget(for: id) else { return nil }
        let code = "S\(target.seasonNumber ?? 0) E\(target.episodeNumber ?? 0)"
        return ContainerPlay(
            resume: watchStatus(id) == .partial,
            span: [code, Format.episodeTitle(target)].compactMap { $0 }.joined(separator: " · "))
    }
}

extension HomeEntry {
    /// `4 of 27 in MCU Chronological` for a title Home plays in a playlist or collection.
    public var containerLine: String? {
        if let playlist, let progress = playlistProgress { return ContainerPlace(progress)?.line(in: playlist.name) }
        if let collection, let progress = collectionProgress {
            return ContainerPlace(progress)?.line(in: collection.name)
        }
        return nil
    }
}

extension CatalogModel {
    /// The profile's place in `container`, whose play order is `items`: the server's while it answers
    /// with a status this client knows, else the replica's anchor, current until the server says
    /// otherwise. Nil when it has none.
    public func place(in container: ProgressContainer, items: [UID]) async -> ContainerPlace? {
        let answered: ContainerPlace?
        do {
            switch container {
            case .playlist(let id):
                let answer = try await client.getPlaylistProgress(path: .init(profileId: profileId, playlistId: id))
                if case .notFound = answer { return nil }
                answered = ContainerPlace(try answer.ok.body.json)
            case .collection(let id):
                let answer = try await client.getCollectionProgress(
                    path: .init(profileId: profileId, collectionId: id))
                if case .notFound = answer { return nil }
                answered = ContainerPlace(try answer.ok.body.json)
            }
        } catch {
            answered = nil
        }
        if let answered { return answered }
        return try? await replica.read { [profileId] db in
            try Self.storedPlace(db, profileId, container, items: items)
        }
    }

    /// The replica's anchor alone, never asking the server: what a tile's menu reads, one per tile.
    public func keptPlace(in container: ProgressContainer, items: [UID]) async -> ContainerPlace? {
        try? await replica.read { [profileId] db in try Self.storedPlace(db, profileId, container, items: items) }
    }

    /// The anchor row: its seq while that row still holds its item, else the item's first row, else the
    /// rows from its seq on; resuming while that item has a position.
    nonisolated static func storedPlace(
        _ db: Database, _ profile: UID, _ container: ProgressContainer, items: [UID]
    ) throws -> ContainerPlace? {
        guard
            let row = try Row.fetchOne(
                db,
                sql: "SELECT seq, item_id FROM \(container.table) WHERE account_id = ? AND \(container.column) = ?",
                arguments: [profile, container.id])
        else { return nil }
        let seq: Int = row["seq"]
        let item: UID? = row["item_id"]
        let index =
            if let item, items.indices.contains(seq), items[seq] == item {
                seq
            } else if let item, let first = items.firstIndex(of: item) {
                first
            } else {
                min(seq, items.count)
            }
        guard items.indices.contains(index) else {
            return ContainerPlace(status: .complete, index: items.count, count: items.count, itemId: nil)
        }
        let position =
            try Int64.fetchOne(
                db, sql: "SELECT position_ms FROM watch_state WHERE account_id = ? AND item_id = ?",
                arguments: [profile, items[index]]) ?? 0
        return ContainerPlace(
            status: position > 0 ? .resuming : .next, index: index, count: items.count, itemId: items[index])
    }

    /// Start over: a new run from the first row, which `play` then plays.
    public func startOver(_ container: ProgressContainer, first itemId: UID) async {
        await write { try await queue.moveProgress(container, to: 0, itemId: itemId, restart: true, as: profileId) }
    }

    /// Skip to next: moves the place past row `index`, to `next` or, after the last row, complete.
    public func skip(_ container: ProgressContainer, from index: Int, itemId: UID, next: UID?) async {
        await write {
            try await queue.moveProgress(
                container, to: index, itemId: itemId, skip: true, landing: next.map { (index + 1, $0) },
                as: profileId)
        }
    }

    public func clearProgress(_ container: ProgressContainer) async {
        await write { try await queue.clearProgress(container, as: profileId) }
    }

    private func write(_ body: () async throws -> Void) async {
        do {
            try await body()
            error = nil
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
        await heard(.watched)
    }
}
