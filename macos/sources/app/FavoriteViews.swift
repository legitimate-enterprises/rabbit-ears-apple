import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Favorite beside a title's Play: a star, filled amber once the profile has starred it.
struct FavoriteButton: View {
    @Environment(AppModel.self) private var app
    let id: UID
    /// Beside Now Playing's Shuffle and Repeat, which are named too.
    var titled = false

    var body: some View {
        let on = app.favorites.contains(id)
        let icon = on ? "star.fill" : "star"
        Button {
            Task { await app.setFavorite(!on, id) }
        } label: {
            Group {
                if titled { Label("Favorite", systemImage: icon) } else { Image(systemName: icon) }
            }
            .foregroundStyle(on ? Theme.amber : .white)
        }
        .buttonStyle(SecondaryButtonStyle()).fixedSize()
        .help("Favorite")
        .accessibilityLabel("Favorite")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Add to or Remove from Favorites, in a tile's or row's menu, where no star is on screen.
struct FavoriteMenuItem: View {
    @Environment(AppModel.self) private var app
    let id: UID

    var body: some View {
        let on = app.favorites.contains(id)
        Button {
            Task { await app.setFavorite(!on, id) }
        } label: {
            Label(on ? "Remove from Favorites" : "Add to Favorites", systemImage: on ? "star.slash" : "star")
        }
    }
}
