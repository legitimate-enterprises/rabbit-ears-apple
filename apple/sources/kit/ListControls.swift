import Foundation
import Observation
import RabbitEarsAPI

/// A library list with sort and filter controls. Collections, playlists and
/// stations have none: their order is their content.
public enum LibraryList: String, CaseIterable, Sendable {
    case movies, shows, albums, artists, songs, videos, channels

    /// Its sorts in menu order, the default first; Artists has none, always A to Z.
    public var sorts: [LibrarySort] {
        switch self {
        case .movies, .shows: [.recentlyAdded, .title, .released, .lastWatched]
        case .albums: [.recentlyAdded, .title, .artist, .year]
        case .artists: []
        case .songs: [.title, .artist, .album, .recentlyAdded]
        case .videos: [.newest, .oldest, .title, .channel, .length, .recentlyPlayed]
        case .channels: [.title, .latestVideo]
        }
    }

    /// Its filters in order. Kids is an adult's alone, and Downloaded only where the device keeps downloads.
    public func filters(adult: Bool, downloads: Bool) -> [ListFilter] {
        let filters: [ListFilter] =
            switch self {
            case .movies, .shows: [.unwatched, .inProgress, .favorites, .kids, .downloaded]
            case .albums, .artists, .songs: [.favorites, .downloaded]
            case .videos: [.unwatched, .inProgress, .favorites, .downloaded]
            case .channels: [.unwatched]
            }
        return filters.filter { ($0 != .kids || adult) && ($0 != .downloaded || downloads) }
    }

    /// The one-value filter it offers after its toggles, if any.
    public var pick: ListPick? {
        switch self {
        case .movies, .shows, .albums, .artists, .songs: .genre
        case .videos: .channel
        case .channels: nil
        }
    }

    /// What a row of it is called, as the count says it.
    public var noun: String {
        switch self {
        case .movies: "movie"
        case .shows: "show"
        case .albums: "album"
        case .artists: "artist"
        case .songs: "song"
        case .videos: "video"
        case .channels: "channel"
        }
    }

    /// `38 of 412 movies` with a filter on, else `412 movies`; without the noun, as a title's count beside it.
    public func count(_ shown: Int, of total: Int, filtered: Bool, noun: Bool = true) -> String {
        let all = noun ? (total == 1 ? "1 \(self.noun)" : "\(total.formatted()) \(self.noun)s") : total.formatted()
        return filtered ? "\(shown.formatted()) of \(all)" : all
    }
}

/// One order a list can take, each in one fixed direction.
public enum LibrarySort: String, CaseIterable, Sendable {
    case recentlyAdded, title, released, lastWatched, artist, year, album, newest, oldest, channel, length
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
        case .oldest: "Oldest"
        case .channel: "Channel"
        case .length: "Length"
        case .recentlyPlayed: "Recently played"
        case .latestVideo: "Latest video"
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

/// A filter that is on or off. Downloaded is the one every list shares, which `DownloadStore` holds.
public enum ListFilter: String, CaseIterable, Sendable {
    case unwatched = "Unwatched"
    case inProgress = "In progress"
    case favorites = "Favorites"
    case kids = "Kids"
    case downloaded = "Downloaded"
}

/// A filter that takes one value: a genre, or a video's channel.
public enum ListPick: String, Sendable {
    case genre = "Genre"
    case channel = "Channel"

    /// The menu's entry for no value.
    public var any: String { "Any \(rawValue.lowercased())" }

    /// The tag's label: `Genre`, or `Genre: Comedy` once one is picked.
    public func label(_ name: String?) -> String { name.map { "\(rawValue): \($0)" } ?? rawValue }
}

/// One value a list's Genre or Channel filter can take.
public struct ListChoice: Identifiable, Hashable, Sendable {
    public let id: UID
    public let name: String

    public init(id: UID, name: String) {
        self.id = id
        self.name = name
    }

    public init(_ genre: Genre) { self.init(id: genre.id, name: genre.name) }

    public init(_ channel: YouTubeChannel) { self.init(id: channel.id, name: channel.title) }
}

/// What a list's filters hold. They combine: a row shows only when it matches every one.
public struct ListFilters: Equatable, Sendable {
    public var on: Set<ListFilter> = []
    /// The genre or channel picked; nil is any.
    public var pick: UID?

    public init(on: Set<ListFilter> = [], pick: UID? = nil) {
        self.on = on
        self.pick = pick
    }

    /// How many are on, as the Filter button's badge counts them.
    public var count: Int { on.count + (pick == nil ? 0 : 1) }

    public var isEmpty: Bool { count == 0 }

    public mutating func toggle(_ filter: ListFilter) {
        if on.contains(filter) { on.remove(filter) } else { on.insert(filter) }
    }

    /// What is on, as a TV's Filter button says it: `Unwatched · Comedy`, or `None`.
    public func summary(_ offered: [ListFilter], pickName: String?) -> String {
        let parts = offered.filter(on.contains).map(\.rawValue) + (pick == nil ? [] : [pickName].compactMap { $0 })
        return parts.isEmpty ? "None" : parts.joined(separator: " · ")
    }
}

/// Each list's sort, remembered per profile on this device, and its
/// filters, which last until the app quits.
@MainActor
@Observable
public final class ListControls {
    @ObservationIgnored private let defaults: UserDefaults
    private var sorts: [String: LibrarySort] = [:]
    private var filters: [String: ListFilters] = [:]

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// A stored sort the list no longer offers reads as its default.
    public func sort(_ list: LibraryList, profile: UID) -> LibrarySort {
        let key = Self.key(list, profile)
        let chosen = sorts[key] ?? defaults.string(forKey: key).flatMap(LibrarySort.init(rawValue:))
        return chosen.flatMap { list.sorts.contains($0) ? $0 : nil } ?? list.sorts.first ?? .title
    }

    public func setSort(_ sort: LibrarySort, _ list: LibraryList, profile: UID) {
        let key = Self.key(list, profile)
        sorts[key] = sort
        defaults.set(sort.rawValue, forKey: key)
    }

    public func filters(_ list: LibraryList, profile: UID) -> ListFilters {
        filters[Self.key(list, profile)] ?? .init()
    }

    public func setFilters(_ filters: ListFilters, _ list: LibraryList, profile: UID) {
        self.filters[Self.key(list, profile)] = filters
    }

    static func key(_ list: LibraryList, _ profile: UID) -> String { "sort.\(list.rawValue).\(profile)" }
}

extension AppModel {
    /// The filters `list` offers the active profile on this device, in order.
    public func filtersOffered(_ list: LibraryList) -> [ListFilter] {
        list.filters(adult: activeProfile?.kind == .adult, downloads: downloads != nil)
    }

    public func sort(_ list: LibraryList) -> LibrarySort {
        guard let profile = activeProfile?.id else { return list.sorts.first ?? .title }
        return lists.sort(list, profile: profile)
    }

    public func setSort(_ sort: LibrarySort, for list: LibraryList) {
        guard let profile = activeProfile?.id else { return }
        lists.setSort(sort, list, profile: profile)
    }

    /// `list`'s filters for the active profile, with Downloaded as every list shares it.
    public func filters(_ list: LibraryList) -> ListFilters {
        guard let profile = activeProfile?.id else { return .init() }
        var filters = lists.filters(list, profile: profile)
        if downloads?.downloadedOnly == true { filters.on.insert(.downloaded) }
        filters.on.formIntersection(filtersOffered(list))
        return filters
    }

    /// Downloaded goes to every list that offers it.
    public func setFilters(_ filters: ListFilters, for list: LibraryList) {
        guard let profile = activeProfile?.id else { return }
        let downloaded = filters.on.contains(.downloaded)
        if filtersOffered(list).contains(.downloaded), let downloads, downloads.downloadedOnly != downloaded {
            downloads.downloadedOnly = downloaded
        }
        var kept = filters
        kept.on.remove(.downloaded)
        lists.setFilters(kept, list, profile: profile)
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
