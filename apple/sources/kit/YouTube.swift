import Foundation
import GRDB
import RabbitEarsAPI

public typealias YouTubeChannel = Components.Schemas.YouTubeChannel
public typealias YouTubeVideo = Components.Schemas.YouTubeVideo
public typealias YouTubeVideoSort = Components.Schemas.YouTubeVideoSort
public typealias YouTubeChannelSort = Components.Schemas.YouTubeChannelSort

extension YouTubeVideoSort {
    /// The Sort menu's name for it.
    public var title: String {
        switch self {
        case .newest: "Newest"
        case .oldest: "Oldest"
        case .title: "Title"
        case .channel: "Channel"
        case .length: "Length"
        case .played: "Recently played"
        }
    }
}

/// What the YouTube screen shows. Unwatched is Videos filtered by a chip, so only Videos and Channels are tabs.
public enum YouTubeTab: String, CaseIterable, Sendable {
    case videos = "Videos"
    case channels = "Channels"
    case unwatched = "Unwatched"

    public static let tabs: [YouTubeTab] = [.videos, .channels]

    /// The tab this sits under.
    public var tab: YouTubeTab { self == .channels ? .channels : .videos }
}

/// A page of videos, with how many the listing holds in all, which the replica counts.
public struct VideoPage: CountedPage {
    public let items: [YouTubeVideo]
    public let nextOffset: Int?
    public let total: Int
}

extension [YouTubeChannel] {
    /// Those the Channels list's filters keep: under Unwatched, each with a video the profile has not watched.
    public func matching(_ filters: ListFilters) -> [YouTubeChannel] {
        filters.on.contains(.unwatched) ? filter { $0.unwatchedCount > 0 } : self
    }
}

/// Channel: the header and every video in the chosen order.
public struct ChannelDetail: Equatable, Sendable {
    public let channel: YouTubeChannel
    public let videos: [YouTubeVideo]
}

/// Video: the video, More from its channel, newest first, and the
/// channel's videos the profile browses just before and after it, oldest
/// first.
public struct VideoDetail: Equatable, Sendable {
    public let video: YouTubeVideo
    public let moreFromChannel: [YouTubeVideo]
    public var previous: YouTubeVideo?
    public var next: YouTubeVideo?
    /// Whom its channel is for, which a video follows.
    public var channelAudience: Audience = .adults
}

/// Reads the YouTube catalog for the active profile from the replica, as
/// the server's views let it see, and marks its watch state.
@MainActor
public final class YouTubeModel {
    public let client: Client
    public let replica: Replica
    public let queue: ActionQueue
    public let profileId: UID

    public init(client: Client, replica: Replica, queue: ActionQueue, profileId: UID) {
        self.client = client
        self.replica = replica
        self.queue = queue
        self.profileId = profileId
    }

    /// One page of the Videos view, with how many match in all; `query` is the toolbar search.
    public func videos(
        sort: YouTubeVideoSort = .newest, reversed: Bool = false, channelId: UID? = nil, unwatched: Bool = false,
        inProgress: Bool = false,
        favorites: Bool = false, onDevice: Set<UID>? = nil, query: String? = nil, offset: Int? = nil,
        limit: Int = 100
    ) async throws -> VideoPage {
        let filter = YouTubeRows.VideoFilter(
            channelId: channelId, unwatched: unwatched, inProgress: inProgress, favorites: favorites,
            onDevice: onDevice, query: query.map { String($0.prefix(200)) }, sort: sort.rawValue, reversed: reversed,
            limit: limit,
            offset: offset ?? 0)
        return try await read { db, me in
            let (items, next) = try YouTubeRows.videos(db, me, filter)
            return VideoPage(items: items, nextOffset: next, total: try YouTubeRows.countVideos(db, me, filter))
        }
    }

    /// Every video the profile browses, as the count's "of 412".
    public func videoTotal() async throws -> Int {
        try await read { db, me in try YouTubeRows.countVideos(db, me, .init()) }
    }

    public func channels(sort: YouTubeChannelSort = .title, reversed: Bool = false) async throws -> [YouTubeChannel] {
        try await read { db, me in try YouTubeRows.channels(db, me, sort: sort.rawValue, reversed: reversed) }
    }

    public func channel(_ id: UID, sort: YouTubeVideoSort = .newest) async throws -> ChannelDetail {
        try await read { db, me in
            let channel = try found(YouTubeRows.channels(db, me, id: id, audience: .open))
            let videos = try YouTubeRows.videos(db, me, .init(channelId: id, sort: sort.rawValue, limit: .max - 1)).0
            return ChannelDetail(channel: channel, videos: videos)
        }
    }

    public func video(_ id: UID) async throws -> VideoDetail {
        try await read { db, me in
            let video = try found(YouTubeRows.videos(db, me, .init(id: id, audience: .open)).0)
            let more = try YouTubeRows.videos(db, me, .init(channelId: video.channelId, limit: 13)).0
            let around = try YouTubeRows.neighbors(db, me, of: video)
            func one(_ id: UID?) throws -> YouTubeVideo? {
                try id.flatMap { try YouTubeRows.videos(db, me, .init(id: $0)).0.first }
            }
            let channel = try YouTubeRows.channels(db, me, id: video.channelId, audience: .open).first
            return VideoDetail(
                video: video, moreFromChannel: Array(more.filter { $0.id != id }.prefix(12)),
                previous: try one(around.previous), next: try one(around.next),
                channelAudience: channel?.shownAudience.value1 ?? .adults)
        }
    }

    public func setWatched(_ watched: Bool, channel id: UID) async throws {
        try await call { try await markChannel(id, watched: watched) }
    }

    /// Any adult marks whom a channel is for; kids under rating ceilings see one for everyone or kids.
    public func setAudience(_ audience: Audience, channel id: UID) async throws {
        try await call { try await queue.setAudience(audience, for: id, as: profileId) }
    }

    /// Marks a selection of channels and videos; a channel marks each video.
    public func setWatched(_ watched: Bool, items ids: [UID]) async throws {
        try await call { try await queue.putWatchStates(watched, items: ids, as: profileId, in: replica) }
    }

    public func setAudience(_ audience: Audience, channels ids: [UID]) async throws {
        try await call { try await queue.setAudiences(audience, for: ids, as: profileId) }
    }

    private func read<T: Sendable>(_ body: @escaping @Sendable (Database, UID) throws -> T) async throws -> T {
        let profile = profileId
        return try await call { try await replica.read { try body($0, profile) } }
    }

    private func call<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch { throw AppError.from(error, unauthorized: .signedOut) }
    }
}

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

extension YouTubeVideo {
    /// How far through its resume position is; nil with none.
    public var progress: Double? {
        guard positionMs > 0, let durationMs, durationMs > 0 else { return nil }
        return min(1, Double(positionMs) / Double(durationMs))
    }

    /// Home's line under a video: `Workbench Weekly · 23m left`.
    public var resumeLine: String {
        "\(channelTitle) · \(Format.remaining(ms: max(0, (durationMs ?? 0) - positionMs)))"
    }
}

extension Item {
    /// A video as the player's item. The player sends only the id and shows
    /// the title, so a video stands in as a movie there; nothing else may
    /// read its kind.
    public init(video: YouTubeVideo) {
        self.init(
            id: video.id, libraryId: video.libraryId, kind: .movie, parsedTitle: video.title,
            metadata: .init(
                status: .matched, title: video.title, overview: video.overview,
                runtimeMinutes: video.durationMs.map { Int(($0 + 30_000) / 60_000) }),
            addedAt: video.addedAt, createdAt: video.addedAt, modifiedAt: video.addedAt)
    }
}

extension Format {
    /// When a video came out: `today`, `3 days ago`, `last month`.
    /// `day` is the API's calendar date; a future or unreadable one reads today or nothing.
    public static func published(_ day: String, now: Date = .now, calendar: Calendar = .current) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
            let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
            let days = calendar.dateComponents([.day], from: date, to: calendar.startOfDay(for: now)).day
        else { return "" }
        func ago(_ count: Int, _ unit: String) -> String { count == 1 ? "last \(unit)" : "\(count) \(unit)s ago" }
        switch days {
        case ..<1: return "today"
        case 1: return "yesterday"
        case 2..<7: return "\(days) days ago"
        case 7..<30: return ago(days / 7, "week")
        case 30..<365: return ago(days / 30, "month")
        default: return ago(days / 365, "year")
        }
    }
}
