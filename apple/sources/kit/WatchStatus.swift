import Foundation
import RabbitEarsAPI

/// How much of a title or container the profile has watched.
public enum WatchStatus: Equatable, Sendable {
    case unwatched, partial, watched

    /// A single title; being watched outranks a position left by a replay.
    public init(watched: Bool, inProgress: Bool) {
        self = watched ? .watched : inProgress ? .partial : .unwatched
    }

    /// A container of `total` titles of which `unwatched` are not watched. One in progress
    /// makes it partial even while every child is unwatched. One with nothing to watch is watched.
    public init(unwatched: Int, of total: Int, inProgress: Bool = false) {
        if unwatched <= 0 || total <= 0 {
            self = .watched
        } else {
            self = unwatched < total || inProgress ? .partial : .unwatched
        }
    }
}

extension WatchStatus {
    /// The corner mark of a tile or row; nil once watched, which has none.
    public var dotSymbol: String? {
        switch self {
        case .unwatched: "circle.fill"
        case .partial: "circle.lefthalf.filled"
        case .watched: nil
        }
    }

    public var dotLabel: String? {
        switch self {
        case .unwatched: "Unwatched"
        case .partial: "Partly watched"
        case .watched: nil
        }
    }

    /// The detail screen's toggle shows the same dot, and a ring once watched.
    public var buttonSymbol: String { dotSymbol ?? "circle" }

    public var buttonLabel: String { self == .watched ? "Mark as unwatched" : "Mark as watched" }

    /// What the toggle sets: watched from either unfinished state, unwatched from watched.
    public var toggled: Bool { self != .watched }
}

extension Catalog {
    /// A show or season by its episodes; any other item by its own watch state.
    public func watchStatus(_ id: Item.ID) -> WatchStatus {
        guard let item = item(id) else { return .watched }
        if item.kind == .show || item.kind == .season {
            let episodes = episodes(under: id)
            return WatchStatus(
                unwatched: unwatchedCount(id), of: episodes.count,
                inProgress: episodes.contains { isInProgress($0.id) })
        }
        return WatchStatus(watched: isWatched(id), inProgress: isInProgress(id))
    }

    /// A collection by the movies the profile may see in it.
    public func watchStatus(ofMovies ids: [Item.ID]) -> WatchStatus {
        WatchStatus(
            unwatched: ids.filter { !isWatched($0) }.count, of: ids.count,
            inProgress: ids.contains { isInProgress($0) })
    }
}

extension YouTubeVideo {
    public var watchStatus: WatchStatus { WatchStatus(watched: watched, inProgress: positionMs > 0) }
}

extension YouTubeChannel {
    /// The channel row carries counts only, so a channel whose videos are all unwatched is
    /// unwatched even when one is in progress.
    public var watchStatus: WatchStatus { WatchStatus(unwatched: unwatchedCount, of: videoCount) }
}
