import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A title's details after Play: the watched button, the star, then More.
struct DetailControls: View {
    @Environment(CatalogModel.self) private var model
    let item: Item
    var editionId: UID?
    var inProgress: Bool?
    var together: WatchTogetherModel?
    var startOver: (() -> Void)?

    var body: some View {
        let status = model.catalog.watchStatus(item.id)
        WatchedButton(status: status) { Task { await model.setWatched(status.toggled, for: item) } }
        FavoriteButton(id: item.id)
        MoreButton {
            TitleMenu(
                item: item, editionId: editionId, inProgress: inProgress, together: together, startOver: startOver)
        }
    }
}

/// A title's right-click menu: Select, Go to details where a click plays it, then the tile's own section
/// and its More.
struct ItemContextMenu: View {
    let item: Item
    /// Play from here, as inside a playlist or collection; else the title alone.
    var play: (() -> Void)?
    /// The pages this tile is on, whose Go to it leaves out.
    var here: Set<MenuGoTo> = []
    var details: (() -> Void)?

    var body: some View {
        SelectMenuItem()
        if let details {
            Button("Go to details", action: details)
            Divider()
        }
        TitleMenu(item: item, tile: true, here: here, play: play)
    }
}

/// A video's right-click menu: Select, then the tile's own section and its More.
struct VideoContextMenu: View {
    let video: YouTubeVideo
    var here: Set<MenuGoTo> = []
    var play: (() -> Void)?

    var body: some View {
        SelectMenuItem()
        VideoMenu(video: video, tile: true, here: here, play: play)
    }
}
