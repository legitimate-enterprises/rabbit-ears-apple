import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A details screen's star, its only favorites control.
struct FavoriteButton: View {
    @Environment(AppModel.self) private var app
    let id: UID

    var body: some View {
        let on = app.favorites.contains(id)
        Button {
            Task { await app.setFavorite(!on, id) }
        } label: {
            Star(on: on)
        }
        .buttonStyle(TVButtonStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Amber while on, except under focus, where FocusLift's dark text reads on its light fill.
    private struct Star: View {
        @Environment(\.isFocused) private var focused
        let on: Bool

        var body: some View {
            let label = Image(systemName: on ? "star.fill" : "star").accessibilityLabel("Favorite")
            if on && !focused { label.foregroundStyle(Theme.amber) } else { label }
        }
    }
}

/// A tile's long-press item, where no star is on screen.
struct FavoriteMenuItem: View {
    @Environment(AppModel.self) private var app
    let id: UID

    var body: some View {
        let on = app.favorites.contains(id)
        Button(on ? "Remove from Favorites" : "Add to Favorites", systemImage: on ? "star.slash" : "star") {
            Task { await app.setFavorite(!on, id) }
        }
    }
}
