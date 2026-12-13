import AVFoundation
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The model and its AVPlayer are built once per request, not on every
/// re-render of the browsing views behind it.
struct PlayerScreen: View {
    let request: PlayRequest
    let client: Client
    let endpoint: ServerEndpoint
    let profileId: UID
    let capabilities: SystemCapabilities
    let close: () -> Void
    @Environment(CatalogModel.self) private var catalog
    @State private var model: PlayerModel?
    @State private var output: AVPlayerOutput?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model, let output { PlayerSurface(request: request, close: close, model: model, output: output) }
        }
        .task {
            let output = AVPlayerOutput()
            let model = PlayerModel(
                client: client, replica: catalog.replica, endpoint: endpoint, profileId: profileId,
                item: request.item, output: output, capabilities: capabilities, device: "Apple TV",
                playlistId: request.queue?.playlistId, index: request.queue?.playIndex,
                collectionId: request.queue?.collectionId)
            self.output = output
            self.model = model
            await model.start(request)
        }
        .onDisappear { request.together?.detach() }
    }
}

extension PlayerSurface {
    enum Popup { case quality, subtitles }
    enum Focus: Hashable {
        case surface, pill, subtitles, next
        case option(Int)
        case chapter(Int)
    }

    /// While in sync, play, pause and seek go to the other member too, and the model applies them here.
    var together: WatchTogetherModel? { request.together?.inSync == true ? request.together : nil }

    func play() {
        if let together { Task { await together.play() } } else { output.play() }
    }

    func pause() {
        if let together { Task { await together.pause() } } else { output.pause() }
        Task { await model.reportPosition() }
    }
}
