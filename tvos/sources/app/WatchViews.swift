import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A tile's or row's corner mark: a full dot while unwatched, a half dot while partly watched, none once watched.
struct WatchDot: View {
    let status: WatchStatus

    var body: some View {
        if let symbol = status.dotSymbol, let label = status.dotLabel {
            Image(systemName: symbol)
                .resizable().foregroundStyle(Theme.amber).frame(width: 22, height: 22)
                .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 3)).padding(14)
                .accessibilityLabel(label)
        }
    }
}

/// A details screen's watched toggle, beside the star: a ring once watched, which unwatches it.
struct WatchedButton: View {
    let status: WatchStatus
    let action: () -> Void

    var body: some View {
        Button(action: action) { Mark(status: status) }
            .buttonStyle(TVButtonStyle())
    }

    /// Amber, except under focus, where FocusLift's dark text reads on its light fill.
    private struct Mark: View {
        @Environment(\.isFocused) private var focused
        let status: WatchStatus

        var body: some View {
            let label = Image(systemName: status.buttonSymbol).accessibilityLabel(status.buttonLabel)
            if focused { label } else { label.foregroundStyle(Theme.amber) }
        }
    }
}

/// The watched toggle of a title, show or season; a container marks every episode under it.
struct ItemWatchedButton: View {
    @Environment(CatalogModel.self) private var model
    let item: Item

    var body: some View {
        let status = model.catalog.watchStatus(item.id)
        WatchedButton(status: status) { Task { await model.setWatched(status.toggled, for: item) } }
    }
}

/// The ellipsis beside the star: what a details page keeps out of its row. Absent while it holds nothing.
struct MoreButton: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    var startOver: (() -> Void)?
    var together: WatchTogetherModel?
    /// A movie's or episode's, for the Audio More holds.
    var cuts: EditionChoice?
    var dismiss: (() -> Void)?
    /// A show's or season's episodes, for the Shuffle More holds.
    var shuffling: [Item] = []
    /// The title whose For More ends with, for an adult.
    var title: Item?
    /// A channel's or video's For, which More ends with; nil but for an adult.
    var audience: AudienceMenu?

    var body: some View {
        let canTogether = together?.canOpen == true
        let shuffles = shuffling.contains(where: VideoQueue.shuffles)
        let picksAudio = cuts?.audioChoices.isEmpty == false
        let rules = title.map { app.itemMenuActions($0.kind).kidsRules } == true
        if startOver != nil || canTogether || dismiss != nil || shuffles || picksAudio || rules || audience != nil {
            Menu {
                if shuffles {
                    Button("Shuffle", systemImage: "shuffle") {
                        browser.shuffle(shuffling, downloads: app.downloads, profile: catalog.profileId)
                    }
                }
                if let startOver { Button("Start over", systemImage: "arrow.counterclockwise", action: startOver) }
                if let cuts { AudioPicker(cuts: cuts) }
                if canTogether, let together {
                    Button("Watch together", systemImage: "person.2") { Task { await together.open() } }
                }
                if let dismiss { Button("Dismiss", systemImage: "xmark", action: dismiss) }
                if rules, let title {
                    Divider()
                    TitleAudienceMenu(item: title)
                }
                if let audience {
                    Divider()
                    audience
                }
            } label: {
                Image(systemName: "ellipsis").accessibilityLabel("More")
            }
            .buttonStyle(TVButtonStyle())
        }
    }
}
