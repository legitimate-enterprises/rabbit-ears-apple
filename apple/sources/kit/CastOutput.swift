import Foundation
import RabbitEarsAPI

/// One connected Cast receiver's media and message channels, as the
/// Google Cast SDK gives them; a recorder in tests.
@MainActor
public protocol CastChannel: AnyObject {
    /// JSON on `CastMessage.namespace`.
    func send(_ message: String)
    var onMessage: ((String) -> Void)? { get set }
    func load(_ request: CastLoad)
    func play()
    func pause()
    func seek(toMs ms: Int64)
    func stop()
    var status: CastStatus { get }
    /// `status` changed.
    var onStatus: (() -> Void)? { get set }
}

/// The receiver's media status, as its last report and the time since give it.
public struct CastStatus: Equatable, Sendable {
    public enum State: Sendable { case idle, loading, buffering, playing, paused }

    public var state: State
    public var positionMs: Int64
    public var durationMs: Int64?

    public init(state: State, positionMs: Int64, durationMs: Int64? = nil) {
        (self.state, self.positionMs, self.durationMs) = (state, positionMs, durationMs)
    }
}

public enum CastError: Error { case noCapabilities }

/// A Cast receiver running the Rabbit Ears receiver app, once it has said
/// what it plays. Its messages go to the output that loaded last.
@MainActor
public final class CastReceiver {
    public let channel: any CastChannel
    /// The receiver's capability snapshot; its network group is a placeholder.
    public let snapshot: CapabilitySnapshot
    /// Where the receiver reaches the server.
    public let server: String
    public let name: String
    weak var active: CastOutput?

    init(channel: any CastChannel, snapshot: CapabilitySnapshot, server: String, name: String) {
        (self.channel, self.snapshot, self.server, self.name) = (channel, snapshot, server, name)
        channel.onMessage = { [weak self] text in self?.active?.heard(text) }
        channel.onStatus = { [weak self] in self?.active?.onPlayingChange?() }
    }

    /// Asks the receiver for its capabilities; throws when none come within `timeout`.
    public static func connect(
        _ channel: any CastChannel, server: String, name: String, timeout: Duration = .seconds(10)
    ) async throws -> CastReceiver {
        let wait = CapabilityWait()
        channel.onMessage = { text in
            if case .capabilities(let snapshot) = CastMessage(text) { wait.finish(.success(snapshot)) }
        }
        let snapshot: CapabilitySnapshot
        do {
            snapshot = try await wait.value(timeout: timeout) { channel.send(CastMessage.getCapabilities) }
        } catch {
            channel.onMessage = nil
            throw error
        }
        return CastReceiver(channel: channel, snapshot: snapshot, server: server, name: name)
    }

    /// `own`'s network group in place of the receiver's placeholder: only this device knows its path and quality pick.
    func snapshot(network own: CapabilitySnapshot) -> CapabilitySnapshot {
        var snapshot = snapshot
        snapshot.network = own.network
        return snapshot
    }
}

@MainActor
private final class CapabilityWait {
    private var continuation: CheckedContinuation<CapabilitySnapshot, any Error>?

    func value(timeout: Duration, ask: () -> Void) async throws -> CapabilitySnapshot {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            ask()
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finish(.failure(CastError.noCapabilities))
            }
        }
    }

    func finish(_ result: Result<CapabilitySnapshot, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

/// A player's output on a Cast receiver: the video or music player loads
/// streams there and mirrors its media status. The receiver reports the
/// session's position itself, ends it, retunes stations and picks up
/// fallbacks; the player only starts sessions for it.
@MainActor
public final class CastOutput: VideoOutput, AudioOutput {
    public let receiver: CastReceiver
    /// The title and subtitle the receiver shows for the next stream loaded.
    public var metadata: () -> (title: String, subtitle: String?)
    /// Streams are a station's, which the receiver retunes itself.
    public var station = false
    public var onFailure: ((String) -> Void)?
    public var onStall: (() -> Void)?
    public var onExternalChange: (() -> Void)?
    /// The receiver played the stream to its end.
    public var onEnd: (() -> Void)?
    public var onPlayingChange: (() -> Void)?
    public var onInterruption: ((AudioInterruption) -> Void)?
    /// The receiver moved to a stream of its own.
    public var onStream: ((PlaybackStream) -> Void)?
    /// The receiver ended the session, stopped or failed, at this position; playback may go on here from it.
    public var onStopped: ((Int64) -> Void)?
    private let fileType: (URL) async -> String?
    private var loads = 0
    private var lastPositionMs: Int64 = 0
    /// Play or pause said before the receiver has the stream decides whether it plays as it loads.
    private var autoplay = true

    /// `fileType` answers the MIME type the server serves a file stream at a URL as.
    public init(
        receiver: CastReceiver, metadata: @escaping () -> (title: String, subtitle: String?),
        fileType: @escaping (URL) async -> String? = CastOutput.servedType
    ) {
        self.receiver = receiver
        self.metadata = metadata
        self.fileType = fileType
    }

    private var channel: (any CastChannel)? { receiver.active === self ? receiver.channel : nil }

    /// Loads the stream on the receiver; `url` is where this device reaches it, to ask the type of a file.
    public func load(_ stream: PlaybackStream, from url: URL) {
        receiver.active = self
        loads += 1
        let mine = loads
        let (title, subtitle) = metadata()
        lastPositionMs = stream.positionMs
        Task {
            let type = stream.streamKind == .hls ? nil : await fileType(url)
            guard mine == loads, receiver.active === self else { return }
            guard
                let load = CastLoad(
                    stream, server: receiver.server, fileType: type, station: station, title: title, subtitle: subtitle,
                    autoplay: autoplay)
            else {
                onFailure?("The stream names an address off the server")
                return
            }
            receiver.channel.load(load)
        }
    }

    /// A LOAD needs the stream, which `load(_:from:)` has.
    public func load(_ url: URL, startingAt seconds: Double, bufferGoal: TimeInterval) {}
    public func load(_ url: URL) {}

    public func play() {
        autoplay = true
        channel?.play()
    }
    public func pause() {
        autoplay = false
        channel?.pause()
    }
    public func seek(toMs ms: Int64) { channel?.seek(toMs: ms) }

    /// The receiver keeps its own clock, so the start is a seek and play when the delay has passed.
    public func play(atMs ms: Int64, after delay: TimeInterval) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            self?.seek(toMs: ms)
            self?.play()
        }
    }

    /// Stops the receiver and leaves it, so nothing it says reaches this output again.
    public func stop() {
        lastPositionMs = positionMs
        channel?.stop()
        if receiver.active === self { receiver.active = nil }
    }

    private var status: CastStatus? { channel?.status }

    public var positionMs: Int64 {
        guard let status, status.state != .idle else { return lastPositionMs }
        lastPositionMs = status.positionMs
        return status.positionMs
    }
    public var durationMs: Int64? { status?.durationMs }
    public var isPaused: Bool { status?.state == .paused }
    public var isPlaying: Bool { status?.state == .playing }
    public var isBuffering: Bool { status?.state == .buffering || status?.state == .loading }
    public var isExternal: Bool { true }
    public var readiness: VideoReadiness {
        switch status?.state {
        case .playing, .paused: .ready
        case .buffering: .buffering
        default: .starting
        }
    }

    /// The receiver measures nothing for the sender; it reports position itself.
    public func telemetry() async -> Components.Schemas.ThroughputTelemetry {
        .init(measuredBitrate: 0, bufferMs: 0, stallCount: 0)
    }

    func heard(_ text: String) {
        switch CastMessage(text) {
        case .stream(let stream): onStream?(stream)
        case .ended(let reason, let positionMs):
            lastPositionMs = positionMs
            if reason == "finished" { onEnd?() } else { onStopped?(positionMs) }
        default: break
        }
    }

    /// The Content-Type the server answers a HEAD of `url` with.
    public nonisolated static func servedType(_ url: URL) async -> String? {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let response = try? await URLSession.shared.data(for: request).1
        return (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
    }
}
