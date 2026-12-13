import Foundation
import RabbitEarsAPI

/// A playlist's play order as its page plays it: the rows with a title or video, in order, as `VideoQueue` keeps them.
public struct PlayOrderRows: Sendable {
    public let rows: [PlayOrderRow]

    public init(_ rows: [PlayOrderRow]) { self.rows = rows.filter { $0.item != nil || $0.video != nil } }

    /// What `CatalogModel.place(in:items:)` reads the place against.
    public var ids: [UID] { rows.map(\.itemId) }

    /// What `ContainerPlay` names in its span.
    public var titles: [String] { rows.map { $0.item.map(Catalog.title) ?? $0.video?.title ?? "" } }

    /// What Watched marks.
    public var items: [Item] { rows.compactMap { $0.item ?? $0.video.map(Item.init(video:)) } }

    /// The entry the current-row marker sits on.
    public func entry(at index: Int?) -> UID? {
        guard let index, rows.indices.contains(index) else { return nil }
        return rows[index].entryId
    }

    /// A video by its own mark, a title by the catalog's.
    public func watchStatus(_ catalog: Catalog) -> WatchStatus {
        let unwatched = rows.filter { !($0.video?.watched ?? catalog.isWatched($0.itemId)) }.count
        let inProgress = rows.contains { ($0.video?.positionMs ?? 0) > 0 || catalog.isInProgress($0.itemId) }
        return WatchStatus(unwatched: unwatched, of: rows.count, inProgress: inProgress)
    }
}

/// The YouTube screen's views: the board's videos and channels, then YouTube playlists and stations.
public enum YouTubeView: Hashable, Sendable {
    case board(YouTubeTab)
    case playlists, stations

    /// Playlists shows when `playlists`, as `PlaylistsModel.offersView` decides.
    public static func views(playlists: Bool) -> [YouTubeView] {
        YouTubeTab.tabs.map(Self.board) + (playlists ? [.playlists] : []) + [.stations]
    }

    public var title: String {
        switch self {
        case .board(let tab): tab.rawValue
        case .playlists: "Playlists"
        case .stations: "Stations"
        }
    }
}
