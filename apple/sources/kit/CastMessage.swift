import Foundation
import RabbitEarsAPI

/// What the Rabbit Ears Cast receiver says on the app's own namespace.
public enum CastMessage: Equatable, Sendable {
    /// Its capability snapshot, whose network group is a placeholder for the sender's own.
    case capabilities(CapabilitySnapshot)
    /// It moved to a stream itself, as on a station's retune or a server fallback.
    case stream(PlaybackStream)
    /// Its session ended: `finished`, `stopped` or `error`.
    case ended(reason: String, positionMs: Int64)

    public static let namespace = "urn:x-cast:enterprises.legitimate.rabbitears"
    public static let getCapabilities = #"{"type":"getCapabilities"}"#

    private struct Envelope: Decodable {
        let type: String
        let snapshot: CapabilitySnapshot?
        let stream: PlaybackStream?
        let reason: String?
        let positionMs: Int64?
    }

    /// Nil for anything else the receiver may say.
    public init?(_ text: String) {
        guard let message = try? JSONDecoder().decode(Envelope.self, from: Data(text.utf8)) else { return nil }
        switch message.type {
        case "capabilities":
            guard let snapshot = message.snapshot else { return nil }
            self = .capabilities(snapshot)
        case "stream":
            guard let stream = message.stream else { return nil }
            self = .stream(stream)
        case "ended": self = .ended(reason: message.reason ?? "error", positionMs: message.positionMs ?? 0)
        default: return nil
        }
    }
}

/// A standard Cast media LOAD of one stream, as the receiver expects it.
public struct CastLoad: Equatable, Sendable {
    public struct CustomData: Codable, Equatable, Sendable {
        public let server: String
        public let stream: PlaybackStream
        public let sessionId: String
    }

    public let url: URL
    public let contentType: String
    /// A station's stream, which the receiver retunes at its end; it loads as a LIVE stream.
    public let station: Bool
    public let title: String
    public let subtitle: String?
    public let startSeconds: Double
    /// Plays as it loads; a paused song moving there waits paused.
    public let autoplay: Bool
    public let customData: CustomData

    /// `server` is where the receiver reaches the server; `fileType` the
    /// MIME type the server serves a file stream as. Nil when the stream
    /// names anything off the server, which the receiver must not fetch.
    public init?(
        _ stream: PlaybackStream, server: String, fileType: String?, station: Bool, title: String, subtitle: String?,
        autoplay: Bool = true
    ) {
        guard Self.onServer(stream.streamUrl), stream.sidecars.allSatisfy({ Self.onServer($0.url) }),
            stream.streamKey.map(Self.isKey) ?? true, let url = URL(string: server + stream.streamUrl)
        else { return nil }
        self.url = url
        // shortcut: a file whose type the server did not say plays as MP4, as the receiver assumes too.
        contentType = stream.streamKind == .hls ? "application/x-mpegurl" : fileType ?? "video/mp4"
        self.station = station
        self.title = title
        self.subtitle = subtitle
        startSeconds = Double(stream.positionMs) / 1000
        self.autoplay = autoplay
        customData = CustomData(server: server, stream: stream, sessionId: stream.sessionId.description)
    }

    /// A path beneath the server, naming no scheme, host or user of its own.
    static func onServer(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), let url = URL(string: path) else { return false }
        return url.scheme == nil && url.host() == nil && url.user() == nil
    }

    /// The receiver puts the key in the paths it calls, as for the artwork; the server's keys are hex.
    private static func isKey(_ key: String) -> Bool {
        !key.isEmpty && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// customData as the Cast SDK takes it: JSON objects. The stream goes on as the server sent it, a value
    /// this client does not know included.
    public var customDataObject: Any? {
        (try? DownloadStore.encoder.encode(customData)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }

    /// The base the receiver reaches the server at: an https page may not fetch plain http, so the server's
    /// https public address where it names one, else this device's own.
    public static func server(publicURL: URL?, own: URL) -> String {
        let base = publicURL.flatMap { $0.scheme == "https" ? $0 : nil } ?? own
        var text = base.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }
}
