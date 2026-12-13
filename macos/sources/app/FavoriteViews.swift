import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Favorite beside a title's Play: a star, filled amber once the profile has starred it.
struct FavoriteButton: View {
    @Environment(AppModel.self) private var app
    let id: UID

    var body: some View {
        let on = app.favorites.contains(id)
        let icon = on ? "star.fill" : "star"
        Button {
            Task { await app.setFavorite(!on, id) }
        } label: {
            Image(systemName: icon)
                .foregroundStyle(on ? Theme.amber : .white)
        }
        .buttonStyle(SecondaryButtonStyle()).fixedSize()
        .help("Favorite")
        .accessibilityLabel("Favorite")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A song row's star, after its length: filled amber once the profile has starred the song.
struct SongStar: View {
    @Environment(AppModel.self) private var app
    let id: UID

    var body: some View {
        let on = app.favorites.contains(id)
        Button {
            Task { await app.setFavorite(!on, id) }
        } label: {
            Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? Theme.amber : Theme.secondary)
        }
        .buttonStyle(.plain)
        .help(on ? "Unfavorite" : "Favorite")
        .accessibilityLabel("Favorite")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
