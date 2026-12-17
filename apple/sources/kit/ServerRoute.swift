import Foundation
import HTTPTypes
import Network
import OpenAPIRuntime
import RabbitEarsAPI
import Synchronization

/// What this device keeps of the server it signs in at, from a Me that
/// carries `serverKey`: its id, the pin of its TLS key, and `address`, a
/// hint: the address signed in at, or where the server was last found on
/// its own network.
public struct ServerPin: Codable, Equatable, Sendable {
    public var serverId: UID
    public var spkiSha256: String
    public var address: URL

    public init(serverId: UID, spkiSha256: String, address: URL) {
        (self.serverId, self.spkiSha256, self.address) = (serverId, spkiSha256, address)
    }
}

/// What reaches past HTTP: a TLS handshake that reports the key presented,
/// and Bonjour. Tests pass their own.
public struct LocalNetwork: Sendable {
    /// The pin of the key a TLS handshake with the host and port presents,
    /// whatever it is; throws when no handshake completes.
    public var presentedKey: @Sendable (_ host: String, _ port: Int) async throws -> String
    /// The servers found on the local network, as they are found; it ends when the search gives up.
    public var browse: @Sendable () async -> AsyncStream<FoundServer>

    public init(
        presentedKey: @escaping @Sendable (String, Int) async throws -> String,
        browse: @escaping @Sendable () async -> AsyncStream<FoundServer>
    ) {
        self.presentedKey = presentedKey
        self.browse = browse
    }

    public static let system = LocalNetwork(
        presentedKey: { try await TLSProbe.presentedKey(host: $0, port: $1) },
        browse: { await BonjourBrowser.candidates(for: .seconds(5)) })

    /// Beside a test's transport: no handshake completes and nothing is found.
    static let none = LocalNetwork(
        presentedKey: { _, _ in throw URLError(.secureConnectionFailed) }, browse: { AsyncStream { $0.finish() } })
}

/// Where a server is reached now, beneath the address a session was signed
/// in at, which stays its identity. With a pin, an address on the server's
/// own network is reached over TLS at its host and port with the pin
/// checked, and its media over plain http there; a public https address is
/// reached as it is. Every copy of a `ServerEndpoint` shares one.
public final class ServerRoute: Sendable {
    public enum Change: Equatable, Sendable {
        /// A server only its own network reaches answered at a new address, which replaces the hint.
        case moved(URL)
        /// A server signed in to at its public address is reached on its own network for now.
        case local(URL)
        /// The public address answers again.
        case returned
    }

    /// After a rediscovery finds nothing, triggers within this time only fail, as offline answers do.
    static let rest = Duration.seconds(DownloadStore.offlineGrace)
    /// How long a found address has to answer Health.
    static let patience = Duration.seconds(5)

    private struct State {
        var serverId: UID?
        var pin: String?
        /// Replaces the address signed in at.
        var hint: URL?
        /// The local address a public server was found at.
        var local: URL?
        var network = LocalNetwork.system
        var transport: (any ClientTransport)?
        var changed: (@Sendable (Change) -> Void)?
        var rediscovering: Task<URL?, Never>?
        var failedAt: ContinuousClock.Instant?
        var rechecking = false
    }

    /// The address signed in at.
    let address: URL
    let trust: ServerTrust
    private let state = Mutex(State())

    init(address: URL, trust: ServerTrust = .shared) {
        self.address = address
        self.trust = trust
    }

    public var serverId: UID? { state.withLock { $0.serverId } }
    public var pin: String? { state.withLock { $0.pin } }

    /// Whether the address now used is on the server's own network, reached with the pin over TLS.
    public var pinned: Bool { state.withLock { Self.pinned($0, address) } }

    /// The base every call carrying the token goes to.
    public var apiBase: URL { state.withLock { Self.apiBase($0, address) } }

    /// The base media streams, which carry no token, go to: plain http at a local address.
    public var mediaBase: URL { state.withLock { Self.current($0, address) } }

    /// Takes the server's key, and the hint kept for it.
    func adopt(pin: String, serverId: UID?, hint: URL? = nil) {
        let base = state.withLock {
            $0.pin = pin
            $0.serverId = serverId ?? $0.serverId
            if let hint, hint != address { $0.hint = hint }
            return Self.pinned($0, address) ? Self.apiBase($0, address) : nil
        }
        if let base { trust.pin(pin, at: base) }
    }

    func learn(serverId: UID?) { state.withLock { $0.serverId = $0.serverId ?? serverId } }

    /// What rediscovery uses, and what hears of each change it makes.
    func use(
        network: LocalNetwork, transport: (any ClientTransport)?, changed: (@Sendable (Change) -> Void)?
    ) {
        state.withLock {
            $0.network = network
            $0.transport = transport
            $0.changed = changed
        }
    }

    /// Whether `error`, from a call sent at `base`, says the server is not
    /// there: nothing answered, or the address presented another key than
    /// the pin. An answer from the server, whatever its status, does not.
    func lost(_ error: any Error, at base: URL, refusedBefore: Int) -> Bool {
        if APIError.from(error) != nil || error is CancellationError { return false }
        if trust.refusals(at: base) > refusedBefore { return true }
        guard let code = ((error as? ClientError)?.underlyingError as? URLError ?? error as? URLError)?.code else {
            return false
        }
        if Self.unreachable.contains(code) { return true }
        // At a pinned address, a handshake that fails is another machine's.
        return base.scheme == "https" && trust.pin(at: base) != nil && Self.handshake.contains(code)
    }

    private static let unreachable: Set<URLError.Code> = [
        .cannotConnectToHost, .timedOut, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet,
        .networkConnectionLost,
    ]
    private static let handshake: Set<URLError.Code> = [
        .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
        .serverCertificateHasBadDate, .serverCertificateNotYetValid,
    ]

    /// Looks for the server by its id on the local network, and moves to
    /// the first address that proves it. Joins a search under way; after
    /// one that found nothing, none starts for `rest`. True once found.
    func rediscover() async -> Bool {
        let attempt: Task<URL?, Never>? = state.withLock { state in
            if let running = state.rediscovering { return running }
            guard let id = state.serverId, let pin = state.pin else { return nil }
            if let failed = state.failedAt, ContinuousClock.now - failed < Self.rest { return nil }
            let (network, transport, trust) = (state.network, state.transport, trust)
            let search = Task { await Self.find(id, pin: pin, network: network, transport: transport, trust: trust) }
            state.rediscovering = search
            return search
        }
        guard let attempt else { return false }
        let found = await attempt.value
        let (change, changed): (Change?, (@Sendable (Change) -> Void)?) = state.withLock { state in
            // Another caller waiting on the same search applied it.
            guard state.rediscovering == attempt else { return (nil, nil) }
            state.rediscovering = nil
            guard let found else {
                state.failedAt = .now
                return (nil, nil)
            }
            state.failedAt = nil
            if (state.hint ?? address).scheme == "https" {
                state.local = found
                return (.local(found), state.changed)
            }
            state.hint = found
            return (.moved(found), state.changed)
        }
        if let change { changed?(change) }
        return found != nil
    }

    /// The first server found whose Bonjour id, when it gives one, is
    /// `id`, and whose Health answers `id` over TLS with the pin checked.
    private static func find(
        _ id: UID, pin: String, network: LocalNetwork, transport: (any ClientTransport)?, trust: ServerTrust
    ) async -> URL? {
        for await candidate in await network.browse() {
            if let advertised = candidate.id, advertised != id { continue }
            let plain = candidate.endpoint.baseURL
            let secure = https(plain)
            trust.pin(pin, at: secure)
            let client = Client.connect(to: secure, token: nil, transport: transport)
            let health = try? await within(patience) { try await client.getHealth().ok.body.json }
            if health?.serverId == id { return plain }
        }
        return nil
    }

    /// While a server signed in to at its public address is reached
    /// locally: asks the public address for Health, and goes back to it
    /// when it answers with the server's id.
    func recheckPublic() async {
        let asking: (UID, (any ClientTransport)?)? = state.withLock { state in
            guard state.local != nil, !state.rechecking, let id = state.serverId else { return nil }
            state.rechecking = true
            return (id, state.transport)
        }
        guard let (id, transport) = asking else { return }
        let target = state.withLock { $0.hint ?? address }
        let client = Client.connect(to: target, token: nil, transport: transport)
        let health = try? await Self.within(Self.patience) { try await client.getHealth().ok.body.json }
        let changed: (@Sendable (Change) -> Void)?? = state.withLock { state in
            state.rechecking = false
            guard health?.serverId == id, state.local != nil else { return nil }
            state.local = nil
            return .some(state.changed)
        }
        if let changed { changed?(.returned) }
    }

    private static func current(_ state: State, _ address: URL) -> URL { state.local ?? state.hint ?? address }

    private static func pinned(_ state: State, _ address: URL) -> Bool {
        state.pin != nil && current(state, address).scheme == "http"
    }

    private static func apiBase(_ state: State, _ address: URL) -> URL {
        pinned(state, address) ? https(current(state, address)) : current(state, address)
    }

    /// The same host and port over TLS.
    static func https(_ url: URL) -> URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.port = url.port ?? ServerEndpoint.defaultPort
        parts?.scheme = "https"
        return parts?.url ?? url
    }

    /// `work`, or `URLError.timedOut` once `limit` passes.
    static func within<T: Sendable>(
        _ limit: Duration, _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            defer { group.cancelAll() }
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw URLError(.timedOut)
            }
            return try await group.next()!
        }
    }
}

/// Sends each call to the route's base, beneath the offline layer: when
/// the server is lost there, a rediscovery that finds it sends the call
/// again at its new address, so only one that finds nothing is seen as
/// the server not answering. A POST that timed out or lost its connection
/// is sent again only to a server that moved.
struct RouteMiddleware: ClientMiddleware {
    let route: ServerRoute

    func intercept(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        // A body read once can't be sent a second time.
        var body = body
        if let once = body, once.iterationBehavior == .single {
            body = HTTPBody(try await Data(collecting: once, upTo: .max))
        }
        let base = route.apiBase
        let refused = route.trust.refusals(at: base)
        do {
            return try await next(request, body, Self.rebase(baseURL, onto: base))
        } catch {
            guard route.lost(error, at: base, refusedBefore: refused) else { throw error }
            guard await route.rediscover() else {
                // A refused key cancels the handshake, which would read as the caller giving up.
                throw route.trust.refusals(at: base) > refused ? URLError(.serverCertificateUntrusted) : error
            }
            // Found where it was, the server may have the first one still in hand.
            if request.method == .post, route.apiBase == base, Self.mayHaveArrived(error) { throw error }
            return try await next(request, body, Self.rebase(baseURL, onto: route.apiBase))
        }
    }

    private static func mayHaveArrived(_ error: any Error) -> Bool {
        let code = ((error as? ClientError)?.underlyingError as? URLError ?? error as? URLError)?.code
        return code == .timedOut || code == .networkConnectionLost
    }

    /// `url` with the scheme, host and port of `base`.
    static func rebase(_ url: URL, onto base: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = base.scheme
        parts.host = base.host(percentEncoded: false)
        parts.port = base.port
        return parts.url ?? url
    }
}

/// A TLS handshake alone, which accepts whatever key it is shown and reports its pin.
enum TLSProbe {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var pin: String?
        var continuation: CheckedContinuation<String, any Error>?

        func finish(_ result: Result<String, any Error>) {
            let continuation = lock.withLock {
                defer { self.continuation = nil }
                return self.continuation
            }
            continuation?.resume(with: result)
        }
    }

    static func presentedKey(host: String, port: Int) async throws -> String {
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { throw URLError(.badURL) }
        let queue = DispatchQueue(label: "\(AppIdentifier.base).tls-probe")
        let box = Box()
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(
            tls.securityProtocolOptions,
            { _, trust, complete in
                let pin = ServerTrust.spkiSha256(sec_trust_copy_ref(trust).takeRetainedValue())
                box.lock.withLock { box.pin = pin }
                complete(pin != nil)
            }, queue)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: tls))
        defer { connection.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.lock.withLock { box.continuation = continuation }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let pin = box.lock.withLock { box.pin }
                        box.finish(pin.map { .success($0) } ?? .failure(URLError(.secureConnectionFailed)))
                    case .failed(let error), .waiting(let error): box.finish(.failure(error))
                    case .cancelled: box.finish(.failure(CancellationError()))
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }
}
