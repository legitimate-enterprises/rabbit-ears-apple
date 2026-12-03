import Foundation
import Observation
import RabbitEarsAPI

/// What the YouTube screen lists for the tab, sort and filters in view.
@MainActor
@Observable
public final class YouTubeBoard {
    public private(set) var videos: Pager<YouTubeVideo>?
    public private(set) var channels: [YouTubeChannel] = []
    /// Every video before any filter, for the count's "of 412".
    public private(set) var videoTotal: Int?
    private let youTube: YouTubeModel

    public init(youTube: YouTubeModel) { self.youTube = youTube }

    /// The count and the Channel filter need every channel, whichever tab is chosen.
    public func loadChannels(sort: YouTubeChannelSort = .title, reversed: Bool = false) async {
        channels = (try? await youTube.channels(sort: sort, reversed: reversed)) ?? []
    }

    /// `38 of 412 videos` while a filter or a search is on, else `412 videos`; Channels counts the channels.
    public func caption(_ tab: YouTubeTab, filters: ListFilters, searching: Bool = false) -> String {
        if tab == .channels {
            return LibraryList.channels.count(
                channels.matching(filters).count, of: channels.count, filtered: !filters.isEmpty)
        }
        guard let videos else { return "" }
        return LibraryList.videos.count(
            videos.count, of: videoTotal ?? videos.count, filtered: !filters.isEmpty || searching)
    }

    /// Videos page in as the grid scrolls (`loadMore`), since a library of channels holds thousands.
    /// `onDevice` keeps those downloaded, and `query` those whose title matches.
    public func load(
        _ tab: YouTubeTab, sort: LibrarySort, reversed: Bool = false, filters: ListFilters,
        onDevice: Set<UID>? = nil, query: String? = nil
    ) async {
        if tab == .channels { return await loadChannels(sort: YouTubeChannelSort(sort), reversed: reversed) }
        let youTube = youTube
        let on = filters.on
        let pager = Pager(counted: { offset in
            try await youTube.videos(
                sort: YouTubeVideoSort(sort), reversed: reversed, channelId: filters.pick,
                unwatched: on.contains(.unwatched), inProgress: on.contains(.inProgress),
                favorites: on.contains(.favorites), onDevice: onDevice, query: query, offset: offset)
        })
        if videoTotal == nil { videoTotal = try? await youTube.videoTotal() }
        await pager.loadMore()
        videos = pager
    }

    /// Re-reads what is already listed without resetting it, so a watch-state
    /// change or a return from the player keeps the scroll position and focus.
    public func refresh(_ tab: YouTubeTab, sort: LibrarySort, reversed: Bool = false) async {
        if tab == .channels { return await loadChannels(sort: YouTubeChannelSort(sort), reversed: reversed) }
        videoTotal = (try? await youTube.videoTotal()) ?? videoTotal
        await videos?.refresh()
    }
}
