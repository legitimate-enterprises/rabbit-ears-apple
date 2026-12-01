import AVKit
import RabbitEarsKit
import SwiftUI

/// The layer of a request's picture in picture, shown by whichever of its
/// players is up.
struct VideoSurface: UIViewRepresentable {
    let pip: PictureInPicture
    /// The player's Back, which closing the window it set aside does.
    let close: () -> Void

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.show(pip.layer)
        pip.close = close
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.show(pip.layer)
        pip.close = close
    }

    static func dismantleUIView(_ view: PlayerLayerView, coordinator: ()) { view.release() }
}

final class PlayerLayerView: UIView {
    private var playerLayer: AVPlayerLayer?

    func show(_ layer: AVPlayerLayer) {
        playerLayer = layer
        guard layer.superlayer !== self.layer else { return }
        self.layer.addSublayer(layer)
        setNeedsLayout()
    }

    /// The next title's player may have taken the layer already.
    func release() {
        if playerLayer?.superlayer === layer { playerLayer?.removeFromSuperlayer() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer?.frame = bounds
    }
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.amber)
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
