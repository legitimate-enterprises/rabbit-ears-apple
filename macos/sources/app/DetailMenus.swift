import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The watched button and the star, then details' More menu: Start over while the title is in
/// progress, Watch together, for an adult who may see the title, then Add to playlist, Add to station
/// and Download.
struct DetailMoreMenu: View {
    @Environment(CatalogModel.self) private var model
    let item: Item
    var together: WatchTogetherModel?
    var editionId: UID?
    var startOver: (() -> Void)?
    /// A movie's or episode's, for the Audio More holds.
    var cuts: EditionChoice?
    /// A show's or season's Shuffle, which More holds so the row stays four buttons.
    var shuffle: (() -> Void)?

    var body: some View {
        let status = model.catalog.watchStatus(item.id)
        WatchedButton(status: status) { Task { await model.setWatched(status.toggled, for: item) } }
        FavoriteButton(id: item.id)
        Menu {
            if let shuffle { Button("Shuffle", action: shuffle) }
            if let startOver { Button("Start over", action: startOver).needsServer(.play, item.id) }
            if let cuts { AudioPicker(cuts: cuts) }
            if let together, together.canOpen { Button("Watch together") { Task { await together.open() } } }
            ItemMenuContent(item: item, editionId: editionId)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SecondaryButtonStyle()).fixedSize()
        .accessibilityLabel("More")
    }
}

/// What More on details and a title's right-click menu both show, so the two cannot drift.
struct ItemMenuContent: View {
    @Environment(CatalogModel.self) private var model
    @Environment(AppModel.self) private var app
    let item: Item
    var editionId: UID?
    /// In a tile's or row's menu, which alone offers Favorites: details have their star.
    var onTile = false

    var body: some View {
        let actions = app.itemMenuActions(item.kind, onTile: onTile)
        // A tile holds the item as it was listed; the catalog holds it as changed since.
        let current = model.catalog.item(item.id) ?? item
        // Details have the watched button.
        if onTile {
            let watched = model.catalog.watchStatus(item.id) == .watched
            Button(watched ? "Mark as unwatched" : "Mark as watched") {
                Task { await model.setWatched(!watched, for: item) }
            }
        }
        if model.catalog.isInProgress(item.id) {
            Button("Dismiss") { Task { await model.dismiss(item) } }
        }
        if actions.favorite { FavoriteMenuItem(id: item.id) }
        if actions.kidsRules {
            Section("For") {
                Picker(
                    "For",
                    selection: Binding(
                        get: { current.audience?.value1 },
                        set: { audience in Task { await model.setAudience(audience, for: item) } })
                ) {
                    ForEach(Audience.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.inline).labelsHidden()
                if current.audience != nil {
                    Button("Use rating") { Task { await model.setAudience(nil, for: item) } }
                }
            }
        }
        Divider()
        PlaylistMenu(itemId: item.id, editionId: editionId, kind: PlaylistKind(holding: item.kind))
        DownloadMenu(.item(item, editionId: editionId))
    }
}

/// A title's right-click menu: Play, what More on its details offers, then the tile's own.
struct ItemContextMenu: View {
    let item: Item
    /// Nil where playing is not from here, as a station's entries.
    var play: (() -> Void)?
    var goToShow: (() -> Void)?
    var details: (() -> Void)?

    var body: some View {
        SelectMenuItem()
        if let play { Button("Play", action: play).needsServer(.play, item.id) }
        if let details { Button("Go to details", action: details) }
        if let goToShow { Button("Go to show", action: goToShow) }
        ItemMenuContent(item: item, onTile: true)
    }
}

/// A video's right-click menu: watched, Favorite and Download, with its channel.
struct VideoContextMenu: View {
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var catalog
    let video: YouTubeVideo

    var body: some View {
        SelectMenuItem()
        Button("Play") { browser.play(video) }.needsServer(.play, video.id)
        Button(video.watched ? "Mark as unwatched" : "Mark as watched") {
            Task {
                await catalog.setWatched(!video.watched, for: Item(video: video))
                browser.revision += 1
            }
        }
        if video.positionMs > 0 {
            Button("Dismiss") {
                Task {
                    await catalog.dismiss(Item(video: video))
                    browser.revision += 1
                }
            }
        }
        FavoriteMenuItem(id: video.id)
        Button("Go to channel") { browser.open(.channel(video.channelId)) }
        DownloadMenu(.video(video))
    }
}
