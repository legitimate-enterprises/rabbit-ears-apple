import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The watched toggle, the star, then More, on a movie, show, season or episode: Start over
/// while it is in progress, Watch together, and for an adult whom the title is for and Add to.
struct ItemMoreMenu: View {
    @Environment(CatalogModel.self) private var model
    let item: Item
    var together: WatchTogetherModel?
    var editionId: UID?
    var startOver: (() -> Void)?
    /// A movie's or episode's, for the Audio More holds.
    var cuts: EditionChoice?
    /// A show's or season's Episodes and Shuffle, which More holds so the row stays four buttons.
    var episodes: (() -> Void)?
    var shuffle: (() -> Void)?
    @Binding var target: PlaylistTarget?

    var body: some View {
        let status = model.catalog.watchStatus(item.id)
        WatchedButton(status: status) { Task { await model.setWatched(status.toggled, for: item) } }
        FavoriteButton(id: item.id).buttonStyle(SecondaryButtonStyle())
        Menu {
            if let episodes { Button("Episodes", systemImage: "list.bullet", action: episodes) }
            if let shuffle { Button("Shuffle", systemImage: "shuffle", action: shuffle) }
            if let startOver {
                Button("Start over", systemImage: "arrow.counterclockwise", action: startOver)
                    .needsServer(.play, item.id)
            }
            if let cuts { AudioPicker(cuts: cuts) }
            ItemMenuContent(item: item, together: together, editionId: editionId, target: $target)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button).buttonStyle(SecondaryButtonStyle())
        .accessibilityLabel("More")
    }
}

/// What More on details and a title's long-press menu both show, so the two cannot drift.
struct ItemMenuContent: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var model
    let item: Item
    var together: WatchTogetherModel?
    var editionId: UID?
    @Binding var target: PlaylistTarget?
    var onTile = false

    var body: some View {
        let actions = app.itemMenuActions(item.kind, onTile: onTile)
        // A tile holds the item as it was listed; the catalog holds it as changed since.
        let current = model.catalog.item(item.id) ?? item
        Section {
            // Details have the watched button.
            if onTile {
                let watched = model.catalog.watchStatus(item.id) == .watched
                Button(watched ? "Mark as unwatched" : "Mark as watched", systemImage: "checkmark") {
                    Task { await model.setWatched(!watched, for: item) }
                }
            }
            if model.catalog.isInProgress(item.id) {
                Button("Dismiss", systemImage: "xmark") { Task { await model.dismiss(item) } }
            }
            if actions.favorite { FavoriteMenuItem(id: item.id) }
        }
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
        DownloadMenu(.item(item, editionId: editionId))
        if let together, together.current == nil, together.invite == nil {
            Button("Watch together", systemImage: "person.2") { Task { await together.open() } }
        }
        if actions.addTo {
            Section {
                AddToButtons(
                    target: $target, itemIds: [item.id], kind: PlaylistKind(holding: item.kind),
                    editionId: editionId)
            }
        }
    }
}

/// Where Add to playlist and Add to station open from a tile's menu: sheets on
/// the tab, since the tile that asked may be gone by the time one is answered.
@MainActor
@Observable
final class TitleMenuState {
    var target: PlaylistTarget?
}

extension View {
    func titleMenuHost() -> some View { modifier(TitleMenuHost()) }
}

private struct TitleMenuHost: ViewModifier {
    @State private var state = TitleMenuState()

    func body(content: Content) -> some View {
        content
            .environment(state)
            .addToPlaylist($state.target)
    }
}

/// A title's long-press menu: Select and Play, what More on its details offers, then the tile's own.
struct ItemContextMenu: View {
    @Environment(TitleMenuState.self) private var state: TitleMenuState?
    let item: Item
    /// Nil where playing is not from here, as a station's entries.
    var play: (() -> Void)?
    var selectable = false
    var goToShow: (() -> Void)?
    var details: (() -> Void)?

    var body: some View {
        if selectable { SelectMenuItem(id: item.id) }
        if let play { Button("Play", systemImage: "play.fill", action: play).needsServer(.play, item.id) }
        if let details { Button("Go to details", systemImage: "info.circle", action: details) }
        if let goToShow { Button("Go to show", systemImage: "tv", action: goToShow) }
        ItemMenuContent(
            item: item, target: Binding(get: { state?.target }, set: { state?.target = $0 }), onTile: true)
    }
}
