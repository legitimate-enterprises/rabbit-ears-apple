import Foundation
import RabbitEarsAPI

/// What plays the stream; AVPlayer in the app, a recorder in tests.
@MainActor
public protocol VideoOutput: AnyObject {
    /// bufferGoal is the seconds past the playhead to hold; zero leaves the output its own buffer.
    func load(_ url: URL, startingAt seconds: Double, bufferGoal: TimeInterval)
    /// Loads a stream, which `url` reaches from this device, at its position.
    func load(_ stream: PlaybackStream, from url: URL)
    func play()
    func pause()
    func stop()
    func seek(toMs ms: Int64)
    /// Plays from ms once delay seconds have passed, as precisely as the output can.
    func play(atMs ms: Int64, after delay: TimeInterval)
    var positionMs: Int64 { get }
    var isPaused: Bool { get }
    /// Waiting for media to play, as while a seek fills the buffer.
    var isBuffering: Bool { get }
    var readiness: VideoReadiness { get }
    /// The loaded stream has reached ready since it loaded, so its first frame can show.
    var hasStarted: Bool { get }
    /// Nil until the output knows it.
    var durationMs: Int64? { get }
    /// The picture plays on an AirPlay receiver rather than this device's screen.
    var isExternal: Bool { get }
    func telemetry() async -> Components.Schemas.ThroughputTelemetry
    var onFailure: ((String) -> Void)? { get set }
    var onStall: (() -> Void)? { get set }
    /// `isExternal` changed.
    var onExternalChange: (() -> Void)? { get set }
    /// Shows `rendition` of the stream's HLS subtitle renditions, as an AirPlay receiver draws them; nil shows none.
    func selectSubtitleRendition(_ rendition: SubtitleRendition?)
    /// Plays the file's audio track at `index` of its `count`, once loaded;
    /// an output that finds another number of them leaves its own.
    func selectAudio(at index: Int, of count: Int)
}

extension VideoOutput {
    public func selectAudio(at index: Int, of count: Int) {}
    public var isExternal: Bool { false }
    public var hasStarted: Bool { true }
    public var durationMs: Int64? { nil }
    public func selectSubtitleRendition(_ rendition: SubtitleRendition?) {}
}

/// How near a paused output is to playing at once from where it is.
public enum VideoReadiness: Sendable {
    /// Nothing to load yet, as while the server prepares a transcode.
    case starting
    case buffering
    case ready
}

extension VideoOutput {
    /// Through `together` when given, so every member seeks; otherwise this player alone.
    public func seek(toMs ms: Int64, together: WatchTogetherModel?) {
        if let together { Task { await together.seek(toMs: max(0, ms)) } } else { seek(toMs: max(0, ms)) }
    }
}
