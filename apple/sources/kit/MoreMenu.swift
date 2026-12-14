import Foundation
import RabbitEarsAPI

/// What a More menu, a tile's long-press or right-click menu, or a TV client's More is for.
public enum MenuSubject: Hashable, Sendable {
    case movie, episode, video, song
    case show, season, artist, album, collection, channel
    case playlist(PlaylistKind)

    /// Nil for a kind this client does not know, which offers no menu.
    public init?(_ kind: ItemKind) {
        switch kind {
        case .movie: self = .movie
        case .show: self = .show
        case .season: self = .season
        case .episode: self = .episode
        case .unknown: return nil
        }
    }

    /// A movie, episode, video, show, season, collection, channel or a playlist of those, which carry watch marks.
    public var watchable: Bool {
        switch self {
        case .song, .artist, .album, .playlist(.music): false
        default: true
        }
    }

    var isItem: Bool { [.movie, .episode, .video, .song].contains(self) }

    /// The kind of playlist or station Add to puts it in; a playlist's items go in one of its kind.
    public var playlistKind: PlaylistKind {
        switch self {
        case .movie, .collection: .movies
        case .show, .season, .episode: .tv
        case .song, .album, .artist: .music
        case .video, .channel: .youtube
        case .playlist(let kind): kind
        }
    }

    /// A playlist or collection, which remembers the profile's place in it.
    public var keepsProgress: Bool {
        switch self {
        case .collection, .playlist(.movies), .playlist(.tv), .playlist(.youtube): true
        default: false
        }
    }

    /// The pages its Go to rows open, in order.
    var goTo: [MenuGoTo] {
        switch self {
        case .episode: [.show, .season]
        case .song: [.artist, .album]
        case .video: [.channel]
        case .season: [.show]
        case .album: [.artist]
        default: []
        }
    }

    /// Who For may say it is for: a title through its rating too, a channel or video only by its mark.
    var forChoices: [ForChoice]? {
        switch self {
        case .movie, .show, .season, .episode: [.adults, .everyone, .kids, .byRating]
        case .video, .channel: [.adults, .everyone, .kids]
        default: nil
        }
    }
}

/// A page a Go to row opens; a menu on that page leaves it out.
public enum MenuGoTo: Hashable, Sendable { case show, season, artist, album, channel }

/// A playlist's owner actions its More ends with.
public struct PlaylistOwnerActions: Hashable, Sendable {
    public var share: Bool
    /// A smart playlist's.
    public var editRules: Bool
    public var rename: Bool
    public var delete: Bool

    public init(share: Bool, editRules: Bool, rename: Bool, delete: Bool) {
        (self.share, self.editRules, self.rename, self.delete) = (share, editRules, rename, delete)
    }
}

/// A tile's own first section: what its details have as buttons.
public struct MenuTile: Hashable, Sendable {
    /// Whether Play reads Resume, as the details' Play button does.
    public var resume: Bool
    /// Nil where there is no watch mark, as on music.
    public var watched: Bool?
    public var favorite: Bool

    public init(resume: Bool = false, watched: Bool?, favorite: Bool) {
        (self.resume, self.watched, self.favorite) = (resume, watched, favorite)
    }
}

/// One row of For.
public enum ForChoice: Hashable, Sendable, CaseIterable {
    case adults, everyone, kids, byRating

    /// The mark it sets; By rating clears it.
    public var audience: Audience? {
        switch self {
        case .adults: .adults
        case .everyone: .everyone
        case .kids: .kids
        case .byRating: nil
        }
    }

    /// The row checked for a mark: an unmarked title follows its rating, an unmarked channel is for adults; none
    /// for a mark this client does not know.
    public init?(_ audience: Audience?, channel: Bool) {
        switch audience {
        case .adults: self = .adults
        case .everyone: self = .everyone
        case .kids: self = .kids
        case .unknown: return nil
        case nil: self = channel ? .adults : .byRating
        }
    }

    public var title: String {
        switch self {
        case .adults: "Adults"
        case .everyone: "Everyone"
        case .kids: "Kids"
        case .byRating: "By rating"
        }
    }
}

/// For: a heading that is never chosen, then its choices with the current one checked.
public struct MenuFor: Hashable, Sendable {
    public let choices: [ForChoice]
    public let checked: ForChoice?

    public init(choices: [ForChoice], checked: ForChoice?) {
        self.choices = choices
        self.checked = checked
    }
}

/// One row of a More or tile menu; every client draws these titles and symbols.
public enum MenuEntry: Hashable, Sendable {
    case play(resume: Bool)
    /// Whether it is watched now; the row marks it the other way.
    case markWatched(Bool)
    /// Whether it is a favorite now.
    case favorite(Bool)
    /// A playlist's or collection's place: play its first row in a new run, move past the current one, forget it.
    case startOverProgress, skipToNext, clearProgress
    case startOver, dismiss, watchTogether, download
    case goToShow, goToSeason, goToArtist, goToAlbum, goToChannel
    case addToPlaylist, addToStation
    case share, editRules, rename, delete
    case audience(MenuFor)

    public var title: String {
        switch self {
        case .play(let resume): resume ? "Resume" : "Play"
        case .markWatched(let watched): watched ? "Mark as Unwatched" : "Mark as Watched"
        case .favorite(let on): on ? "Unfavorite" : "Favorite"
        case .startOverProgress, .startOver: "Start over"
        case .skipToNext: "Skip to next"
        case .clearProgress: "Clear progress"
        case .dismiss: "Dismiss"
        case .watchTogether: "Watch Together"
        case .download: "Download"
        case .goToShow: "Go to show"
        case .goToSeason: "Go to season"
        case .goToArtist: "Go to artist"
        case .goToAlbum: "Go to album"
        case .goToChannel: "Go to channel"
        case .addToPlaylist: "Add to playlist"
        case .addToStation: "Add to station"
        case .share: "Share"
        case .editRules: "Edit rules…"
        case .rename: "Rename"
        case .delete: "Delete"
        case .audience: "For"
        }
    }

    public var symbol: String {
        switch self {
        case .play: "play.fill"
        case .markWatched(let watched): watched ? "circle" : "checkmark.circle"
        case .favorite(let on): on ? "star.slash" : "star"
        case .startOverProgress, .startOver: "arrow.counterclockwise"
        case .skipToNext: "forward.end"
        case .clearProgress: "xmark.circle"
        case .dismiss: "xmark"
        case .watchTogether: "person.2"
        case .download: "arrow.down.circle"
        case .goToShow: "tv"
        case .goToSeason: "square.stack"
        case .goToArtist: "music.mic"
        case .goToAlbum: "square.stack"
        case .goToChannel: "play.rectangle"
        case .addToPlaylist: "text.badge.plus"
        case .addToStation: "dot.radiowaves.left.and.right"
        case .share: "person.crop.circle.badge.plus"
        case .editRules: "slider.horizontal.3"
        case .rename: "pencil"
        case .delete: "trash"
        case .audience: "person.3"
        }
    }

    public var destructive: Bool { self == .delete }

    var goTo: MenuGoTo? {
        switch self {
        case .goToShow: .show
        case .goToSeason: .season
        case .goToArtist: .artist
        case .goToAlbum: .album
        case .goToChannel: .channel
        default: nil
        }
    }

    static func goTo(_ target: MenuGoTo) -> MenuEntry {
        switch target {
        case .show: .goToShow
        case .season: .goToSeason
        case .artist: .goToArtist
        case .album: .goToAlbum
        case .channel: .goToChannel
        }
    }
}

/// The sections of a More menu, in order, each one non-empty; clients put a divider between two.
/// A tile's menu leads with its own section, then the same sections.
public struct MoreMenu: Hashable, Sendable {
    public let sections: [[MenuEntry]]

    /// - Parameters:
    ///   - inProgress: an item with a resume position, for Start over and Dismiss.
    ///   - hasProgress: a playlist or collection with a place kept that is not complete.
    ///   - downloads: whether this client downloads and the subject can be downloaded.
    ///   - here: the pages this menu is on, whose Go to it leaves out.
    ///   - owner: a playlist's owner actions, its last section.
    ///   - audience: the For holder's mark: a title's, an episode's or season's show's, a video's channel's.
    ///   - tile: present for a tile's or row's long-press or right-click menu.
    ///   - watchTogether: whether Watch together can open here.
    public init(
        subject: MenuSubject, adult: Bool, inProgress: Bool = false, hasProgress: Bool = false,
        downloads: Bool, here: Set<MenuGoTo> = [], owner: PlaylistOwnerActions? = nil, audience: Audience? = nil,
        tile: MenuTile? = nil, watchTogether: Bool = true
    ) {
        var sections: [[MenuEntry]] = []
        if let tile {
            var top: [MenuEntry] = [.play(resume: tile.resume)]
            if subject.watchable, let watched = tile.watched { top.append(.markWatched(watched)) }
            top.append(.favorite(tile.favorite))
            sections.append(top)
        }
        if subject.keepsProgress, hasProgress { sections.append([.startOverProgress, .skipToNext, .clearProgress]) }
        var first: [MenuEntry] = []
        if subject.isItem, subject != .song, inProgress { first += [.startOver, .dismiss] }
        if subject.watchable, watchTogether { first.append(.watchTogether) }
        if downloads { first.append(.download) }
        sections.append(first)
        sections.append(
            subject.goTo.filter { !here.contains($0) }.map(MenuEntry.goTo)
                + (adult ? [.addToPlaylist, .addToStation] : []))
        if let owner {
            sections.append(
                [
                    owner.share ? .share : nil, owner.editRules ? .editRules : nil, owner.rename ? .rename : nil,
                    owner.delete ? .delete : nil,
                ].compactMap { $0 })
        }
        if adult, let choices = subject.forChoices {
            let channel = subject == .video || subject == .channel
            sections.append([.audience(MenuFor(choices: choices, checked: ForChoice(audience, channel: channel)))])
        }
        self.sections = sections.filter { !$0.isEmpty }
    }
}
