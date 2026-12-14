import Foundation
import HTTPTypes
import OpenAPIRuntime
import OpenAPIURLSession

/// The one place the token is added to a request: only at the scheme, host
/// and port `origin` answers for that request, and never with a user named.
/// A call anywhere else throws before it is sent.
public struct BearerAuth: ClientMiddleware {
    let token: String
    let origin: @Sendable () -> URL

    public init(token: String, origin: @escaping @Sendable () -> URL) {
        self.token = token
        self.origin = origin
    }

    /// `request` carrying the token; nil anywhere else.
    public func authorized(_ request: URLRequest) -> URLRequest? {
        guard let url = request.url, admits(url) else { return nil }
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        // The transport takes the scheme, host and port from baseURL alone, whatever the path.
        guard admits(baseURL) else { throw URLError(.badURL) }
        var request = request
        request.headerFields[.authorization] = "Bearer \(token)"
        return try await next(request, body, baseURL)
    }

    private func admits(_ url: URL) -> Bool {
        let allowed = origin()
        func port(_ url: URL) -> Int? { url.port ?? ["http": 80, "https": 443][url.scheme?.lowercased() ?? ""] }
        return url.user() == nil && url.password() == nil && url.host() != nil
            && url.scheme?.lowercased() == allowed.scheme?.lowercased()
            && url.host()?.lowercased() == allowed.host()?.lowercased() && port(url) == port(allowed)
    }
}

/// Which build on which hardware is asking, on every request: X-Client-Version and X-Device-Model.
public struct DeviceHeaders: ClientMiddleware {
    /// The app's M.m.N, as its bundle states it.
    public static let appVersion =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// The hardware identifier, as `iPhone15,2` or `Mac14,2`; in a simulator, the one it simulates.
    public static let model: String = {
        #if targetEnvironment(simulator)
            if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        #endif
        #if os(macOS)
            let name = "hw.model"
        #else
            let name = "hw.machine"
        #endif
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: bytes)
    }()

    public static let fields: [String: String] = ["X-Client-Version": appVersion, "X-Device-Model": model]

    public init() {}

    public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var request = request
        for (name, value) in Self.fields {
            if let name = HTTPField.Name(name) { request.headerFields[name] = value }
        }
        return try await next(request, body, baseURL)
    }
}

extension Client {
    /// The session every client without its own transport shares. An answer
    /// stalled half a minute fails, rather than after URLSession's minute.
    /// Made on first use, so it takes the URLCache an app sets at launch.
    /// Trusts a pinned address by `ServerTrust.shared`.
    public static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.urlCache = .shared
        return URLSession(configuration: config, delegate: ServerTrust.shared, delegateQueue: nil)
    }()

    /// What every client made without a transport of its own sends through.
    public static var sharedTransport: any ClientTransport {
        URLSessionTransport(configuration: .init(session: session))
    }

    /// `server` is scheme, host and port. A nil token suits sign in and join
    /// only. `middlewares` run before the device's headers and the token are added.
    public static func connect(
        to server: URL,
        token: String?,
        transport: (any ClientTransport)? = nil,
        middlewares: [any ClientMiddleware] = []
    ) -> Client {
        Client(
            serverURL: server.appending(path: "api/v2"),
            configuration: Configuration(dateTranscoder: ServerDates()),
            transport: transport ?? sharedTransport,
            middlewares: middlewares + [DeviceHeaders()] + (token.map { [BearerAuth(token: $0) { server }] } ?? [])
        )
    }
}

/// Reads the server's instants, which carry fractional seconds only when
/// they are not whole seconds; writes them with milliseconds.
public struct ServerDates: DateTranscoder {
    public init() {}

    public func encode(_ date: Date) throws -> String {
        try ISO8601DateTranscoder.iso8601WithFractionalSeconds.encode(date)
    }

    public func decode(_ string: String) throws -> Date {
        do {
            return try ISO8601DateTranscoder.iso8601WithFractionalSeconds.decode(string)
        } catch {
            return try ISO8601DateTranscoder.iso8601.decode(string)
        }
    }
}
