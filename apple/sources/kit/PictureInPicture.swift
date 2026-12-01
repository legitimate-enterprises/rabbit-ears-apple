import AVKit
import SwiftUI

/// The AVPlayer, its layer and picture in picture shared by the players one
/// request plays in turn, so the window carries on into Autoplay's next
/// title. Started from the player's button, picture in picture sets the
/// player aside so the app can be browsed, and closing the window ends
/// playback as Back does, once. Started by the app leaving the foreground,
/// the player stays up, and closing the window pauses it.
@MainActor
public final class PictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    public let player = AVPlayer()
    public let layer = AVPlayerLayer()
    /// Nil where the device has none.
    public let controller: AVPictureInPictureController?
    /// Sets the player aside, or back, calling back once that is on screen.
    public var aside: (Bool, @escaping () -> Void) -> Void = { _, done in done() }
    /// The Back of the player now up.
    public var close: () -> Void = {}
    /// The window up came from the player's button.
    var manual = false
    private var active = false
    /// Return to app was asked for, so the stop that follows closes nothing.
    private var restoring = false
    /// The app closes the window, so no return is wanted.
    private var stopping = false
    private var ended = false

    public init(pictureInPicture: Bool = AVPictureInPictureController.isPictureInPictureSupported()) {
        layer.player = player
        layer.videoGravity = .resizeAspect
        controller = pictureInPicture ? AVPictureInPictureController(playerLayer: layer) : nil
        super.init()
        controller?.delegate = self
        #if os(iOS)
            controller?.canStartPictureInPictureAutomaticallyFromInline = true
        #endif
    }

    /// The player's button.
    public func start() {
        manual = true
        controller?.startPictureInPicture()
    }

    /// Closes the window as its close button does, as music starting must.
    public func stop() {
        guard active else { return }
        stopping = true
        controller?.stopPictureInPicture()
    }

    /// The request is over, by Back or another title: a window still up
    /// goes with it, without a second close.
    public func end() {
        ended = true
        aside(false) {}
        controller?.stopPictureInPicture()
    }

    func started() {
        active = true
        if manual { aside(true) {} }
    }

    func failed() {
        (active, manual) = (false, false)
        aside(false) {}
    }

    func restore(_ done: @escaping (Bool) -> Void) {
        guard !ended, !stopping else { return done(false) }
        restoring = true
        aside(false) { done(true) }
    }

    /// Closed from aside, the player goes without showing again; `end` clears aside as it goes.
    func stopped() {
        defer { (active, manual, restoring, stopping) = (false, false, false, false) }
        guard !ended, !restoring else { return }
        guard manual else { return player.pause() }
        ended = true
        close()
    }

    // AVKit calls these on the main thread.

    public nonisolated func pictureInPictureControllerWillStartPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        MainActor.assumeIsolated { started() }
    }

    public nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error
    ) {
        MainActor.assumeIsolated { failed() }
    }

    public nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        MainActor.assumeIsolated { stopped() }
    }

    public nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        nonisolated(unsafe) let done = completionHandler
        MainActor.assumeIsolated { restore(done) }
    }
}

/// Holds the picture in picture of one request's players: it ends with the
/// request, and music starting closes its window.
public struct PictureInPictureHost<Content: View>: View {
    @Binding var aside: Bool
    let musicPlaying: Bool
    let content: (PictureInPicture) -> Content
    @State private var pip: PictureInPicture?

    public init(
        aside: Binding<Bool>, musicPlaying: Bool, @ViewBuilder content: @escaping (PictureInPicture) -> Content
    ) {
        _aside = aside
        self.musicPlaying = musicPlaying
        self.content = content
    }

    public var body: some View {
        ZStack {
            if let pip { content(pip) }
        }
        .onAppear {
            guard pip == nil else { return }
            let next = PictureInPicture()
            let aside = $aside
            next.aside = { value, done in
                withAnimation(.default) {
                    aside.wrappedValue = value
                } completion: {
                    done()
                }
            }
            pip = next
        }
        .onDisappear { pip?.end() }
        .onChange(of: musicPlaying) { _, playing in
            if playing { pip?.stop() }
        }
    }
}
