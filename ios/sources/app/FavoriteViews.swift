import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A detail screen's star: filled and amber while the title is a favorite.
struct FavoriteButton: View {
    @Environment(AppModel.self) private var app
    let id: UID
    /// The square a plain-styled star takes taps in.
    var side: CGFloat?

    var body: some View {
        let on = app.favorites.contains(id)
        Button {
            Task { await app.setFavorite(!on, id) }
        } label: {
            // Off, the star keeps the color of where it sits: tinted in a toolbar, plain on a button.
            Group {
                if on {
                    Image(systemName: "star.fill").foregroundStyle(Theme.amber)
                } else {
                    Image(systemName: "star")
                }
            }
            .frame(width: side, height: side).contentShape(.rect)
        }
        .accessibilityLabel("Favorite")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Add to or Remove from Favorites, for long-press menus, where no star is on screen.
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
