import Foundation
import RabbitEarsAPI

/// What a movie's, show's, season's or episode's menu offers the active profile beyond watched
/// and Download: the same on details and in a tile's long-press or right-click menu.
public struct ItemMenuActions: Equatable, Sendable {
    /// Kids' content and Use rating, a movie's or a show's; seasons and episodes follow their show.
    public let kidsRules: Bool
    /// Add to playlist and Add to station; adults only, since kids have neither.
    public let addTo: Bool
    /// Add to collection, on a movie.
    public let addToCollection: Bool
    /// Add to or Remove from Favorites, only in a tile's or row's menu: a detail screen has its star.
    public let favorite: Bool

    public init(kind: ItemKind, adult: Bool, onTile: Bool = false) {
        kidsRules = adult && (kind == .movie || kind == .show)
        addTo = adult
        addToCollection = adult && kind == .movie
        favorite = onTile
    }
}

extension AppModel {
    public func itemMenuActions(_ kind: ItemKind, onTile: Bool = false) -> ItemMenuActions {
        ItemMenuActions(kind: kind, adult: activeProfile?.kind == .adult, onTile: onTile)
    }
}
