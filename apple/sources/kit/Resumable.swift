import Foundation
import RabbitEarsAPI

/// One entry of Home's Continue watching: a catalog title or a YouTube video.
public enum Resumable: Identifiable, Sendable {
    case item(Item)
    case video(YouTubeVideo)

    public var id: String {
        switch self {
        case .item(let item): "item/\(item.id)"
        case .video(let video): "video/\(video.id)"
        }
    }

    /// What Resume plays.
    public var itemId: UID {
        switch self {
        case .item(let item): item.id
        case .video(let video): video.id
        }
    }

    /// An episode goes by its show's title.
    public func title(_ catalog: Catalog) -> String {
        switch self {
        case .item(let item): Catalog.title(catalog.show(of: item) ?? item)
        case .video(let video): video.title
        }
    }

    public func line(_ catalog: Catalog) -> String {
        switch self {
        case .item(let item): EpisodeText.line(item, catalog)
        case .video(let video): video.resumeLine
        }
    }

    public func progress(_ catalog: Catalog) -> Double? {
        switch self {
        case .item(let item): catalog.progress(item.id)
        case .video(let video): video.progress
        }
    }
}

/// Home's hero: the latest thing in progress, with the rest of Continue
/// watching beside it. Nothing in progress has no hero.
public struct HomeHero: Sendable {
    public let hero: Resumable
    public let alsoInProgress: [Resumable]

    /// `progress` is Continue watching, latest played first.
    public init?(_ progress: [Resumable]) {
        guard let first = progress.first else { return nil }
        hero = first
        alsoInProgress = Array(progress.dropFirst())
    }
}
