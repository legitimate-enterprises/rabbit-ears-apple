import Foundation
import RabbitEarsAPI

/// One order a list can take, run in its default direction or reversed.
public enum LibrarySort: String, CaseIterable, Sendable {
    case recentlyAdded, title, released, lastWatched, artist, year, album, newest, channel, length
    case recentlyPlayed, latestVideo

    public var title: String {
        switch self {
        case .recentlyAdded: "Recently added"
        case .title: "Title"
        case .released: "Released"
        case .lastWatched: "Last watched"
        case .artist: "Artist"
        case .year: "Year"
        case .album: "Album"
        case .newest: "Newest"
        case .channel: "Channel"
        case .length: "Length"
        case .recentlyPlayed: "Recently played"
        case .latestVideo: "Latest video"
        }
    }

    /// Whether its default direction runs A to Z, as the names do; every other sort runs most first.
    public var ascending: Bool {
        switch self {
        case .title, .artist, .album, .channel: true
        default: false
        }
    }

    /// The listing's own name for it, as the server's sort parameters take it.
    public var key: String {
        switch self {
        case .recentlyAdded: "added"
        case .recentlyPlayed: "played"
        case .latestVideo: "latest"
        default: rawValue
        }
    }
}

extension MusicAlbumSort {
    public init(_ sort: LibrarySort) { self = Self(rawValue: sort.key) ?? .added }
}

extension MusicSongSort {
    public init(_ sort: LibrarySort) { self = Self(rawValue: sort.key) ?? .title }
}

extension YouTubeVideoSort {
    public init(_ sort: LibrarySort) { self = Self(rawValue: sort.key) ?? .newest }
}

extension YouTubeChannelSort {
    public init(_ sort: LibrarySort) { self = Self(rawValue: sort.key) ?? .title }
}
