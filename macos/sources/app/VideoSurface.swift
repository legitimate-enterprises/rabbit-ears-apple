import AVKit
import RabbitEarsKit
import SwiftUI

/// The layer of a request's picture in picture, shown by whichever of its
/// players is up. AVPlayerView starts picture in picture only from its own
/// controls, so the player's button starts it here.
struct VideoSurface: NSViewRepresentable {
    let pip: PictureInPicture
    /// The player's Back, which closing the window it set aside does.
    let close: () -> Void

    func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.show(pip.layer)
        pip.close = close
        return view
    }

    func updateNSView(_ view: PlayerLayerView, context: Context) {
        view.show(pip.layer)
        pip.close = close
    }

    static func dismantleNSView(_ view: PlayerLayerView, coordinator: ()) { view.release() }
}

final class PlayerLayerView: NSView {
    private var playerLayer: AVPlayerLayer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func show(_ layer: AVPlayerLayer) {
        playerLayer = layer
        guard let host = self.layer, layer.superlayer !== host else { return }
        host.addSublayer(layer)
        needsLayout = true
    }

    /// The next title's player may have taken the layer already.
    func release() {
        if let host = layer, playerLayer?.superlayer === host { playerLayer?.removeFromSuperlayer() }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer?.frame = bounds
        CATransaction.commit()
    }
}
