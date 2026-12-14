import Foundation
import RabbitEarsAPI

/// A video's skip amounts, as the lock screen and an AirPlay receiver's remote offer them.
public struct VideoTransport: Equatable, Sendable {
    public let back: SkipSeconds
    public let forward: SkipSeconds

    public init(back: SkipSeconds, forward: SkipSeconds) {
        (self.back, self.forward) = (back, forward)
    }

    /// Plays or pauses through `toggle`, so Watch Together hears it as it
    /// hears the player's own button; play and pause that change nothing do nothing.
    static func perform(
        _ command: RemoteCommand, paused: Bool, toggle: () -> Void, seek: (Int64) -> Void, skip: (Double) -> Void
    ) {
        switch command {
        case .play where paused, .pause where !paused, .toggle: toggle()
        case .seek(let ms): seek(ms)
        case .skip(let seconds): skip(seconds)
        default: break
        }
    }
}

extension VideoTransport {
    /// A buffering video shows as paused, so the lock screen's clock waits with the picture.
    @MainActor
    public func nowPlaying(
        title: String, subtitle: String?, itemId: UID, durationMs: Int64?, output: any VideoOutput
    ) -> NowPlayingInfo {
        NowPlayingInfo(
            title: title, artist: subtitle ?? "", album: "", artworkItemId: itemId, durationMs: durationMs,
            elapsedMs: output.positionMs, playing: !output.isPaused && !output.isBuffering, shuffled: false,
            repeatMode: .off, stopOnly: false, video: self)
    }
}

extension NowPlayingCenter {
    /// Takes the system's transport for a video player and publishes it
    /// each second until the calling task is cancelled. The music player
    /// has given the center up by then, and takes it back once the player
    /// closes, so nothing is cleared here.
    /// The commands go to the player's own `toggle`, `seek` and `skip`.
    public func showVideo(
        _ info: @escaping () -> NowPlayingInfo, output: any VideoOutput, toggle: @escaping () -> Void,
        seek: @escaping (Int64) -> Void, skip: @escaping (Double) -> Void
    ) async {
        onCommand = { [weak output] command in
            guard let output else { return }
            VideoTransport.perform(command, paused: output.isPaused, toggle: toggle, seek: seek, skip: skip)
        }
        while !Task.isCancelled {
            show(info())
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

extension VideoTransport {
    /// What a video station has on, by its clock; nil off the air.
    @MainActor
    public func station(_ station: Station, at now: Date) -> NowPlayingInfo? {
        guard let program = station.onAir.now else { return nil }
        return NowPlayingInfo(
            title: StationText.title(program), artist: station.name, album: "", artworkItemId: program.itemId,
            durationMs: program.durationMs,
            elapsedMs: Int64((StationText.progress(program, at: now).elapsed * 1000).rounded()), playing: true,
            shuffled: false, repeatMode: .off, stopOnly: true, video: self)
    }
}

extension NowPlayingCenter {
    /// As `showVideo`, for a station, which takes only stop.
    public func showStation(_ info: @escaping () -> NowPlayingInfo?, stop: @escaping () -> Void) async {
        onCommand = { command in if command == .stop { stop() } }
        while !Task.isCancelled {
            show(info())
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
