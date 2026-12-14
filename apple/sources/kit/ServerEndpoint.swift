import Foundation
import OpenAPIRuntime
import RabbitEarsAPI

/// The address a Rabbit Ears server is signed in at, which stays the
/// session's identity, and `route`, where it is reached now. 8477 is the
/// server's own port, which answers TLS and plain http.
public struct ServerEndpoint: Equatable, Hashable, Sendable {
    public static let defaultPort = 8477
    public static let `default` = ServerEndpoint(baseURL: URL(string: "http://localhost:8477")!)

    public let baseURL: URL
    /// What the last local check found. Every copy shares it, and it is no
    /// part of the endpoint's identity.
    public let home = HomeLink()
    /// Where the server is reached now. Every copy shares it, and it is no
    /// part of the endpoint's identity.
    public let route: ServerRoute

    public static func == (lhs: ServerEndpoint, rhs: ServerEndpoint) -> Bool { lhs.baseURL == rhs.baseURL }
    public func hash(into hasher: inout Hasher) { hasher.combine(baseURL) }

    public init(baseURL: URL) {
        self.baseURL = baseURL
        route = ServerRoute(address: baseURL)
    }

    /// Reads what a person types or pastes in the Server field, a host, host
    /// and port, or any URL on the server, as the https address a check
    /// tries first: the host, and the port when one other than 443 was given.
    public init?(userInput: String) {
        let text = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        guard var parts = URLComponents(string: text.contains("://") ? text : "https://\(text)"),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = parts.host, !host.isEmpty
        else { return nil }
        parts.scheme = "https"
        parts.user = nil
        parts.password = nil
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url else { return nil }
        self.init(baseURL: url)
    }

    /// Over https, or over TLS with the server's pinned key.
    public var encrypted: Bool { baseURL.scheme == "https" || route.pinned }

    /// The plain http address a check falls back to: this one's port when
    /// it names one, else the server's own.
    var plain: ServerEndpoint {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        parts?.scheme = "http"
        parts?.port = baseURL.port ?? Self.defaultPort
        return ServerEndpoint(baseURL: parts?.url ?? baseURL)
    }

    /// The address as the interface shows it and the Server field reads it
    /// back: the host, and the port only when it is not the default, 443
    /// over https and the server's own over plain http.
    public var display: String {
        var host = baseURL.host(percentEncoded: false) ?? ""
        if host.contains(":") { host = "[\(host)]" }
        let https = baseURL.scheme == "https"
        let port = baseURL.port ?? (https ? 443 : 80)
        return port == (https ? 443 : Self.defaultPort) ? host : "\(host):\(port)"
    }

    /// A server-relative path that carries no token, such as a subtitle
    /// sidecar or the admin pages, as an absolute URL where the server is
    /// reached now; plain http on its own network.
    public func resolve(_ path: String) -> URL {
        Self.resolve(path, at: route.mediaBase, files: true) ?? baseURL
    }

    /// A path that is fetched with the token, at the route's base.
    func resolveAPI(_ path: String) -> URL? {
        Self.resolve(path, at: route.apiBase)
    }

    /// A stream's path as an absolute URL, at the server's own network
    /// address once a local check has confirmed one, else where it is reached now.
    public func resolveStream(_ path: String) -> URL {
        Self.resolve(path, at: home.stream(else: route.mediaBase), files: true) ?? baseURL
    }

    /// The token, carried only to where calls carrying it go now.
    func bearer(_ token: String) -> BearerAuth { BearerAuth(token: token) { [route] in route.apiBase } }

    /// Whether `path` names no scheme, host or user of its own, as every address the server sends is.
    static func serverRelative(_ path: String) -> Bool {
        guard let url = URL(string: path) else { return false }
        return url.scheme == nil && url.host() == nil && url.user() == nil && url.password() == nil
    }

    /// `path` beneath `base` when it is server-relative; with `files`, also
    /// a file URL, as this device makes for what it keeps.
    private static func resolve(_ path: String, at base: URL, files: Bool = false) -> URL? {
        if files, let url = URL(string: path), url.isFileURL, (url.host() ?? "").isEmpty { return url }
        guard serverRelative(path) else { return nil }
        return URL(string: path, relativeTo: base)?.absoluteURL
    }

    /// Whether the stream now playing was resolved at another address than
    /// a stream would be now, and so has to be loaded again.
    public var streamMoved: Bool { home.moved(else: route.mediaBase) }

    /// Whether the server's address is one only a local network reaches.
    public var isLocalNetwork: Bool {
        guard let host = baseURL.host(percentEncoded: false)?.lowercased() else { return false }
        if host == "localhost" || host.hasSuffix(".local") { return true }
        if host.contains(":") {
            return host == "::1" || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe80")
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = labels.compactMap { UInt8($0) }
        guard labels.count == 4, octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}

extension ServerEndpoint {
    /// Whether this device is on the server's own network, by the address
    /// signed in at or by a local check. The playback snapshot reports it as
    /// discovered locally.
    public var atHome: Bool { isLocalNetwork || home.localURL != nil }

    /// Runs a local check through `client`, which is signed in, unless the
    /// address is already local or, when not forced, the last check still
    /// stands: made on `path` within 10 minutes, whatever it found. A check
    /// that fails for any reason means away from home. Tests pass their own
    /// transport and clock.
    public func confirmHome(
        using client: Client, on path: PathFacts, force: Bool = false, transport: (any ClientTransport)? = nil,
        now: Date = Date()
    ) async {
        guard !isLocalNetwork, force || !home.stands(on: path, at: now) else { return }
        await home.refresh(client: client, path: path, transport: transport, now: now)
    }

    /// The snapshot a playback start sends, after the local check its
    /// network group reports.
    public func snapshot(
        _ facts: DeviceFacts, checkedWith client: Client, maxBitrate: Int64?, auto: Bool = false
    ) async -> CapabilitySnapshot {
        await confirmHome(using: client, on: facts.path)
        return CapabilitySnapshotBuilder.snapshot(facts, server: self, maxBitrate: maxBitrate, auto: auto)
    }

    /// A generated API client for this server, signed in as the device when
    /// `token` is given. Error responses throw `APIError`, a device_locked
    /// one after `locked` has run. With `offline`, what is downloaded plays
    /// from the device and answers while the server cannot be reached. Tests
    /// pass their own transport.
    public func client(
        token: String?, transport: (any ClientTransport)? = nil, offline: DownloadStore? = nil,
        locked: (@MainActor @Sendable () -> Void)? = nil
    ) -> Client {
        let middlewares: [any ClientMiddleware] =
            (offline.map { [OfflineMiddleware(store: $0)] } ?? []) + [
                RouteMiddleware(route: route), ErrorMiddleware(locked: locked),
            ] + (token.map { [bearer($0)] } ?? [])
        return Client.connect(
            to: baseURL, token: nil, transport: transport ?? Client.sharedTransport, middlewares: middlewares)
    }
}
