import Foundation
import RabbitEarsAPI

/// What a movie's, show's, season's or episode's menu offers the active profile beyond watched
/// and Download: the same on details and in a tile's long-press or right-click menu.
public struct ItemMenuActions: Equatable, Sendable {
    /// For, an adult's; a season or episode shows and sets its show's, as it follows its show.
    public let kidsRules: Bool
    /// Add to playlist and Add to station; adults only, since kids have neither.
    public let addTo: Bool
    /// Add to or Remove from Favorites, only in a tile's or row's menu: a detail screen has its star.
    public let favorite: Bool

    public init(kind: ItemKind, adult: Bool, onTile: Bool = false) {
        kidsRules = adult
        addTo = adult
        favorite = onTile
    }
}

extension AppModel {
    public func itemMenuActions(_ kind: ItemKind, onTile: Bool = false) -> ItemMenuActions {
        ItemMenuActions(kind: kind, adult: activeProfile?.kind == .adult, onTile: onTile)
    }
}
