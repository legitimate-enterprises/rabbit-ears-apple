import RabbitEarsKit
import SwiftUI

/// The video and station players over the tabs, where picture in picture
/// can set one aside, still playing, while the app is browsed.
struct PlayerOverlay: View {
    @Environment(AppModel.self) private var model
    let browser: Browser
    let catalog: CatalogModel
    let music: MusicPlayer

    var body: some View {
        ZStack {
            if let request = browser.playing, let client = model.client, let endpoint = model.endpoint,
                let profile = model.activeProfile
            {
                PictureInPictureHost(aside: aside, musicPlaying: music.playing) { pip in
                    HandoffGate(request: request, client: client, profileId: profile.id, browser: browser) {
                        browser.playing = nil
                    } player: {
                        PlayerScreen(
                            request: request, client: client, endpoint: endpoint, profileId: profile.id, pip: pip,
                            close: { browser.playing = nil }
                        )
                        .environment(catalog)
                    }
                    .environment(browser)
                    .environment(model)
                    // Rebuilt too for the answer to the handoff prompt, which plays the same title another way.
                    .id(HandoffGate<PlayerScreen>.identity(request))
                }
                // A new request is a new player, even of the title set aside.
                .id(request.id)
                .transition(.move(edge: .bottom))
            }
            if let station = browser.tuning, let client = model.client, let endpoint = model.endpoint,
                let profile = model.activeProfile
            {
                PictureInPictureHost(aside: aside, musicPlaying: music.playing) { pip in
                    StationPlayerScreen(
                        station: station, client: client, replica: model.sync?.replica, endpoint: endpoint,
                        profileId: profile.id, pip: pip,
                        close: { browser.tuning = nil }
                    )
                    .environment(browser)
                }
                .id(station.id)
                .transition(.move(edge: .bottom))
            }
        }
        .opacity(browser.pictureInPicture ? 0 : 1)
        .allowsHitTesting(!browser.pictureInPicture)
        .accessibilityHidden(browser.pictureInPicture)
        // A player closed from aside goes at once, so it never shows on its way out.
        .animation(browser.pictureInPicture ? nil : .default, value: browser.playing == nil && browser.tuning == nil)
    }

    private var aside: Binding<Bool> { Bindable(browser).pictureInPicture }
}
