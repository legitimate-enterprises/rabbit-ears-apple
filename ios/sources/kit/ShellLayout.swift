import RabbitEarsAPI

/// How the app arranges itself for its window's width. An iPad window 1000pt and wider shows the
/// sidebar, one 700pt and wider floats the tab bar at the top, and a narrower one, as Slide Over or
/// a narrow Split View, is the phone's layout, which every iPhone keeps.
public enum ShellLayout: Sendable, Equatable {
    case phone, tabs, sidebar

    public init(pad: Bool, width: Double) {
        self = !pad || width < 700 ? .phone : width < 1000 ? .tabs : .sidebar
    }

    /// The iPad's columns and side-by-side panes, wherever the layout is not the phone's.
    public var wide: Bool { self != .phone }

    /// How many across a grid is.
    public func columns(_ grid: GridKind) -> Int {
        let (phone, tabs, sidebar) =
            switch grid {
            case .posters: (3, 5, 6)
            case .albums: (3, 4, 5)
            case .videos: (2, 3, 3)
            case .homeRow: (3, 5, 7)
            case .wideRow: (2, 3, 4)
            case .onNow: (2, 2, 3)
            }
        switch self {
        case .phone: return phone
        case .tabs: return tabs
        case .sidebar: return sidebar
        }
    }
}

public enum GridKind: Sendable, Equatable {
    case posters, albums, videos
    /// A Home row of posters, which scrolls sideways past those that fit.
    case homeRow
    /// A Home row of wide stills.
    case wideRow
    /// Home's On now cards.
    case onNow
}

/// A top-level destination: a library, Stations, or one playlist.
public enum LibraryTab: Hashable, Sendable, Identifiable {
    case home, tv, movies, music, youtube, stations
    case playlist(UID)

    public var id: Self { self }

    /// The phone's tabs, in order.
    public static let libraries: [LibraryTab] = [.home, .tv, .movies, .music, .youtube]

    /// The library section it shows; Home, Stations and a playlist show none.
    public var section: LibrarySection? {
        switch self {
        case .tv: .tv
        case .movies: .movies
        case .music: .music
        case .youtube: .youtube
        case .home, .stations, .playlist: nil
        }
    }

    /// The tab showing a library section; Home for none.
    public init(_ section: LibrarySection?) {
        self = Self.libraries.first { $0.section == section } ?? .home
    }

    public var title: String {
        switch self {
        case .home: "Home"
        case .tv: "TV"
        case .movies: "Movies"
        case .music: "Music"
        case .youtube: "YouTube"
        case .stations: "Stations"
        case .playlist: "Playlist"
        }
    }

    public var icon: String {
        switch self {
        case .home: "house"
        case .tv: "tv"
        case .movies: "film"
        case .music: "music.note"
        case .youtube: "play.rectangle"
        case .stations: "antenna.radiowaves.left.and.right"
        case .playlist: "music.note.list"
        }
    }

    /// The tabs a layout shows for a server with these libraries; Stations stands beside them only
    /// where the layout is wide. Playlists are the sidebar's, listed apart.
    public static func tabs(_ layout: ShellLayout, sections: Set<LibrarySection>) -> [LibraryTab] {
        libraries.filter { $0.section.map(sections.contains) ?? true } + (layout.wide ? [.stations] : [])
    }

    /// Where the selection stands once the layout, the server's libraries or the playlists change:
    /// Home in place of a tab no longer shown.
    public func kept(_ layout: ShellLayout, sections: Set<LibrarySection>, playlists: Set<UID>) -> LibraryTab {
        switch self {
        case .playlist(let id): layout.wide && playlists.contains(id) ? self : .home
        default: Self.tabs(layout, sections: sections).contains(self) ? self : .home
        }
    }
}
