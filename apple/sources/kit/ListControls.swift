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
        case .videos: [.newest, .title, .channel, .length, .recentlyPlayed]
        case .channels: [.title, .latestVideo]
        }
    }

    /// Its filters in order. Downloaded only where the device keeps downloads.
    public func filters(downloads: Bool) -> [ListFilter] {
        let filters: [ListFilter] =
            switch self {
            case .movies, .shows: [.unwatched, .inProgress, .favorites, .downloaded]
            case .albums, .artists, .songs: [.favorites, .downloaded]
            case .videos: [.unwatched, .inProgress, .favorites, .downloaded]
            case .channels: [.unwatched]
            }
        return filters.filter { $0 != .downloaded || downloads }
    }

    /// The one-value filter it offers after its toggles, if any.
    public var pick: ListPick? {
        switch self {
        case .movies, .shows, .albums, .artists, .songs: .genre
        case .videos: .channel
        case .channels: nil
        }
    }

    /// Whether it offers the For pick: movies and shows, to an adult alone.
    public func offersAudience(adult: Bool) -> Bool { adult && (self == .movies || self == .shows) }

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

/// A filter that is on or off. Downloaded is the one every list shares, which `DownloadStore` holds.
public enum ListFilter: String, CaseIterable, Sendable {
    case unwatched = "Unwatched"
    case inProgress = "In progress"
    case favorites = "Favorites"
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

/// The For pick: who a movie or show is for. Anyone, which filters nothing, then each audience.
public enum ListFor {
    public static let title = "For"
    public static let any = "Anyone"

    /// The options in menu order, Anyone first as nil.
    public static let options: [Audience?] = [nil] + Audience.allCases

    public static func name(_ audience: Audience?) -> String {
        switch audience {
        case nil: any
        case .adults: "Adults"
        case .everyone: "Everyone"
        case .kids: "Kids"
        }
    }

    /// The tag's label: `For`, or `For: Kids` once one is picked.
    public static func label(_ audience: Audience?) -> String { audience.map { "\(title): \(name($0))" } ?? title }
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
public struct ListFilters: Hashable, Sendable {
    public var on: Set<ListFilter> = []
    /// The genre or channel picked; nil is any.
    public var pick: UID?
    /// Who the titles are for; nil is anyone.
    public var audience: Audience?

    public init(on: Set<ListFilter> = [], pick: UID? = nil, audience: Audience? = nil) {
        self.on = on
        self.pick = pick
        self.audience = audience
    }

    /// How many are on, as the Filter button's badge counts them.
    public var count: Int { on.count + (pick == nil ? 0 : 1) + (audience == nil ? 0 : 1) }

    public var isEmpty: Bool { count == 0 }

    public mutating func toggle(_ filter: ListFilter) {
        if on.contains(filter) { on.remove(filter) } else { on.insert(filter) }
    }

    /// What is on, as a TV's Filter button says it: `Unwatched · Comedy`, or `None`.
    public func summary(_ offered: [ListFilter], pickName: String?) -> String {
        let parts =
            offered.filter(on.contains).map(\.rawValue) + (pick == nil ? [] : [pickName].compactMap { $0 })
            + (audience.map { [ListFor.name($0)] } ?? [])
        return parts.isEmpty ? "None" : parts.joined(separator: " · ")
    }
}

/// Each list's sort and its direction, remembered per profile on this device, and its
/// filters, which last until the app quits.
@MainActor
@Observable
public final class ListControls {
    @ObservationIgnored private let defaults: UserDefaults
    private var sorts: [String: (sort: LibrarySort, reversed: Bool)] = [:]
    private var filters: [String: ListFilters] = [:]

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Drops every sort and filter held, once the stored sorts are gone.
    public func forget() {
        sorts = [:]
        filters = [:]
    }

    public func sort(_ list: LibraryList, profile: UID) -> LibrarySort { chosen(list, profile).sort }

    public func reversed(_ list: LibraryList, profile: UID) -> Bool { chosen(list, profile).reversed }

    /// The current sort flips its direction; another starts in its default one.
    public func choose(_ sort: LibrarySort, _ list: LibraryList, profile: UID) {
        let current = chosen(list, profile)
        setSort(sort, list, profile: profile, reversed: current.sort == sort && !current.reversed)
    }

    public func setSort(_ sort: LibrarySort, _ list: LibraryList, profile: UID, reversed: Bool = false) {
        let key = Self.key(list, profile)
        sorts[key] = (sort, reversed)
        defaults.set(sort.rawValue, forKey: key)
        defaults.set(reversed, forKey: "\(key).reversed")
    }

    /// A stored sort the list no longer offers reads as its default, in its default direction; a stored
    /// `oldest` is Videos' Newest reversed.
    private func chosen(_ list: LibraryList, _ profile: UID) -> (sort: LibrarySort, reversed: Bool) {
        let key = Self.key(list, profile)
        let stored = defaults.string(forKey: key)
        let chosen =
            sorts[key]
            ?? (stored == "oldest"
                ? (.newest, true)
                : stored.flatMap(LibrarySort.init(rawValue:)).map { ($0, defaults.bool(forKey: "\(key).reversed")) })
        guard let chosen, list.sorts.contains(chosen.sort) else { return (list.sorts.first ?? .title, false) }
        return chosen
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
        list.filters(downloads: downloads != nil)
    }

    /// Whether `list` offers the active profile the For pick.
    public func offersAudience(_ list: LibraryList) -> Bool {
        list.offersAudience(adult: activeProfile?.kind == .adult)
    }

    public func sort(_ list: LibraryList) -> LibrarySort {
        guard let profile = activeProfile?.id else { return list.sorts.first ?? .title }
        return lists.sort(list, profile: profile)
    }

    /// In its default direction.
    public func setSort(_ sort: LibrarySort, for list: LibraryList) {
        guard let profile = activeProfile?.id else { return }
        lists.setSort(sort, list, profile: profile)
    }

    public func reversed(_ list: LibraryList) -> Bool {
        guard let profile = activeProfile?.id else { return false }
        return lists.reversed(list, profile: profile)
    }

    /// Keeps the current sort.
    public func setReversed(_ reversed: Bool, for list: LibraryList) {
        guard let profile = activeProfile?.id else { return }
        lists.setSort(lists.sort(list, profile: profile), list, profile: profile, reversed: reversed)
    }

    /// As `ListControls.choose`.
    public func chooseSort(_ sort: LibrarySort, for list: LibraryList) {
        guard let profile = activeProfile?.id else { return }
        lists.choose(sort, list, profile: profile)
    }

    /// `list`'s filters for the active profile, with Downloaded as every list shares it.
    public func filters(_ list: LibraryList) -> ListFilters {
        guard let profile = activeProfile?.id else { return .init() }
        var filters = lists.filters(list, profile: profile)
        if downloads?.downloadedOnly == true { filters.on.insert(.downloaded) }
        filters.on.formIntersection(filtersOffered(list))
        if !offersAudience(list) { filters.audience = nil }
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
