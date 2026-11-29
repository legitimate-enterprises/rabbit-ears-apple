import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The star, then More, on a movie, show, season or episode: watched and
/// Watch together, and for an adult the kids' rules and Add to.
struct ItemMoreMenu: View {
    let item: Item
    var together: WatchTogetherModel?
    var editionId: UID?
    @Binding var target: PlaylistTarget?
    var addToCollection: (() -> Void)?

    var body: some View {
        FavoriteButton(id: item.id).buttonStyle(SecondaryButtonStyle())
        Menu {
            ItemMenuContent(
                item: item, together: together, editionId: editionId, target: $target,
                addToCollection: addToCollection)
        } label: {
            Label("More", systemImage: "ellipsis").frame(maxWidth: .infinity)
        }
        .menuStyle(.button).buttonStyle(SecondaryButtonStyle(fullWidth: true))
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
    var addToCollection: (() -> Void)?
    var onTile = false

    var body: some View {
        let actions = app.itemMenuActions(item.kind, onTile: onTile)
        // A tile holds the item as it was listed; the catalog holds it as changed since.
        let current = model.catalog.item(item.id) ?? item
        Section {
            let watched = model.catalog.unwatchedCount(item.id) == 0
            Button(watched ? "Mark as unwatched" : "Mark as watched", systemImage: "checkmark") {
                Task { await model.setWatched(!watched, for: item) }
            }
            if model.catalog.isInProgress(item.id) {
                Button("Dismiss", systemImage: "xmark") { Task { await model.dismiss(item) } }
            }
            if actions.favorite { FavoriteMenuItem(id: item.id) }
            if actions.kidsRules {
                Toggle(
                    "Kids\u{2019} content",
                    isOn: Binding(
                        get: { current.kidsContent == true },
                        set: { on in Task { await model.setKidsContent(on, for: item) } }))
                if current.kidsContentOverride != nil {
                    Button("Use rating") { Task { await model.setKidsContent(nil, for: item) } }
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
                if actions.addToCollection, let addToCollection {
                    Button("Add to collection", systemImage: "rectangle.stack.badge.plus", action: addToCollection)
                }
            }
        }
    }
}

/// Where Add to playlist, Add to station and Add to collection open from a tile's menu: sheets on
/// the tab, since the tile that asked may be gone by the time one is answered.
@MainActor
@Observable
final class TitleMenuState {
    var target: PlaylistTarget?
    var collecting: UID?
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
            .sheet(item: Binding(get: { state.collecting.map(Collecting.init) }, set: { state.collecting = $0?.id })) {
                AddToCollectionSheet(movieId: $0.id).presentationDetents([.medium, .large])
            }
    }

    private struct Collecting: Identifiable { let id: UID }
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
    var remove: (() -> Void)?

    var body: some View {
        if selectable { SelectMenuItem(id: item.id) }
        if let play { Button("Play", systemImage: "play.fill", action: play).needsServer(.play, item.id) }
        if let details { Button("Go to details", systemImage: "info.circle", action: details) }
        if let goToShow { Button("Go to show", systemImage: "tv", action: goToShow) }
        ItemMenuContent(
            item: item,
            target: Binding(get: { state?.target }, set: { state?.target = $0 }),
            addToCollection: { state?.collecting = item.id }, onTile: true)
        if let remove {
            Button("Remove from collection", systemImage: "minus.circle", role: .destructive, action: remove)
        }
    }
}
