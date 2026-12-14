import Foundation
import RabbitEarsAPI

/// The server this device talks to: its address and what it is called.
extension AppModel {
    /// What the interface calls the place the person is in until a server is known.
    public static let productName = "Rabbit Ears"

    /// The name of the server this device signs in at, as it last said, from
    /// the store until it answers.
    public var serverName: String {
        // Reading `endpoint` makes a sign-in elsewhere redraw what shows this.
        name(of: endpoint?.baseURL ?? store.server)
    }

    /// Whether the server this device signs in at is reached over https or
    /// over TLS with its pinned key; one agreed to over plain http is
    /// marked Not encrypted wherever it shows.
    public var serverEncrypted: Bool {
        _ = routeRevision
        if let endpoint { return endpoint.encrypted }
        return store.server?.scheme != "http" || store.serverKey != nil
    }

    /// The signed-in server's version, as its Health last said this launch.
    public var serverVersion: String? { endpoint.flatMap { serverVersions[$0.baseURL] } }

    /// The name of a server checked or picked before signing in.
    public func serverName(at server: ServerEndpoint?) -> String { name(of: server?.baseURL) }

    /// Asks the server its name; no answer, or one without a name, keeps
    /// what is known. Only the stored server's name is kept between launches.
    public func learnName(_ server: ServerEndpoint) async { try? await health(server) }

    /// Whether the signed-in server answers now, asked past every kept and
    /// downloaded answer, which stand in for it while it is gone.
    public func serverAnswers() async -> Bool {
        guard let endpoint else { return false }
        return (try? await endpoint.client(token: nil, transport: transport).getHealth().ok) != nil
    }

    /// The last server as the Server field shows it.
    public var lastServer: String { store.server.map { ServerEndpoint(baseURL: $0).display } ?? "" }

    /// Where the server at a typed, pasted or found address answers, having
    /// sent it nothing but requests for its Health. https is asked first.
    /// Without an answer there, a TLS handshake at the host and the
    /// server's port pins whatever key it presents, and Health must then
    /// answer with that key. Only when that handshake fails is a host on
    /// the local network asked over plain http, unless this device last
    /// signed in to it over https; one that answers there and names an
    /// https public address is reached at that address once its own Health
    /// answers over https. Throws why https failed.
    public func check(_ address: String) async throws -> ServerEndpoint {
        guard let secure = ServerEndpoint(userInput: address) else { throw AppError.badServer }
        if let answered = checked[secure] { return answered }
        var answered = secure
        do {
            try await health(secure)
        } catch {
            guard error as? AppError != .notFound(secure.display) else { throw error }
            if let pinned = try await trustOnFirstUse(secure.plain) {
                answered = pinned
            } else {
                let signedInSecurely =
                    store.server?.scheme == "https" && store.server?.host() == secure.baseURL.host()
                guard secure.isLocalNetwork, !signedInSecurely, (try? await health(secure.plain)) != nil else {
                    throw error
                }
                answered = await verifiedPublic(of: secure.plain) ?? secure.plain
            }
        }
        checked[secure] = answered
        // What the field shows afterwards hides the server's own port, and must lead back here.
        if let shown = ServerEndpoint(userInput: answered.display) { checked[shown] = checked[shown] ?? answered }
        return answered
    }

    /// Where `server` said it is reached from outside its network, whether
    /// or not that answers from here: the address to show a person.
    public func publicAddress(of server: ServerEndpoint) -> URL? { publicURLs[server.baseURL] }

    /// Where a Cast receiver reaches the active server; nil, and so no casting, without an https public address.
    public var castServer: String? { endpoint.flatMap { CastLoad.server(publicURL: publicAddress(of: $0)) } }

    /// The https public address `server` names, once its own Health answers there.
    private func verifiedPublic(of server: ServerEndpoint) async -> ServerEndpoint? {
        guard let url = publicURLs[server.baseURL], url.scheme == "https",
            let candidate = ServerEndpoint(userInput: url.absoluteString), (try? await health(candidate)) != nil
        else { return nil }
        return candidate
    }

    /// Whether `server` is plain http that this device has yet to be told to use.
    public func needsOptIn(_ server: ServerEndpoint) -> Bool { (try? secure(server)) == nil }

    /// The person's yes to plain http at `server`, kept for it from then on.
    public func connectUnencrypted(to server: ServerEndpoint) { store.insecureServers.insert(server.baseURL) }

    /// The checked server at `address`, for a request that carries a password or a code.
    func chosen(_ address: String) async throws -> ServerEndpoint { try secure(await check(address)) }

    /// Plain http is for a server on the local network that the person has
    /// agreed to, or that this device last signed in at; anywhere else the
    /// password and token would cross the internet in the clear.
    func secure(_ endpoint: ServerEndpoint) throws -> ServerEndpoint {
        let agreed = store.server == endpoint.baseURL || store.insecureServers.contains(endpoint.baseURL)
        guard endpoint.encrypted || (endpoint.isLocalNetwork && agreed) else { throw AppError.insecureServer }
        return endpoint
    }

    /// `plain`'s host and port over TLS with the key its handshake
    /// presents pinned, once Health answers there; nil when the handshake
    /// fails, as an older server's or one not yet set up does. Throws why
    /// Health did not answer after a handshake.
    private func trustOnFirstUse(_ plain: ServerEndpoint) async throws -> ServerEndpoint? {
        guard let host = plain.baseURL.host(percentEncoded: false), let port = plain.baseURL.port else { return nil }
        let network = network
        guard let pin = try? await ServerRoute.within(checkTimeout, { try await network.presentedKey(host, port) })
        else { return nil }
        let pinned = ServerEndpoint(baseURL: plain.baseURL)
        pinned.route.adopt(pin: pin, serverId: nil)
        pinned.route.learn(serverId: try await health(pinned).serverId)
        return pinned
    }

    /// Asks `server` for its Health, waiting `checkTimeout`, and keeps the
    /// name and public address it gives. Throws why none came, as `AppError.unchecked`.
    @discardableResult
    private func health(_ server: ServerEndpoint) async throws -> Components.Schemas.Health {
        let client = server.client(token: nil, transport: transport)
        let health: Components.Schemas.Health
        do {
            health = try await ServerRoute.within(checkTimeout) { try await client.getHealth().ok.body.json }
        } catch {
            throw AppError.unchecked(error, host: server.display)
        }
        if server.baseURL == store.server { keepTimeZone(health.timeZone) }
        serverVersions[server.baseURL] = health.version
        publicURLs[server.baseURL] = health.publicUrl.flatMap(URL.init(string:)).flatMap {
            ["http", "https"].contains($0.scheme) && $0.host() != nil ? $0 : nil
        }
        guard let name = health.serverName, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return health }
        serverNames[server.baseURL] = name
        if server.baseURL == store.server { store.serverName = name }
        return health
    }

    /// The stored server, reached by its kept key and address hint when it has them.
    static func stored(_ server: URL, _ key: ServerPin?) -> ServerEndpoint {
        let endpoint = ServerEndpoint(baseURL: server)
        if let key { endpoint.route.adopt(pin: key.spkiSha256, serverId: key.serverId, hint: key.address) }
        return endpoint
    }

    /// Pins the stored server's key before anything connects, as a
    /// background relaunch's downloads do as soon as their session exists.
    public static func trustStoredKey(_ store: any CredentialStore) {
        if let server = store.server { _ = stored(server, store.serverKey) }
    }

    /// Gives a session's route what it rediscovers with, and what it found to keep.
    @discardableResult
    func prepare(_ endpoint: ServerEndpoint) -> ServerEndpoint {
        let route = endpoint.route
        route.use(network: network, transport: transport) { [weak self] change in
            Task { @MainActor in await self?.routeChanged(change, of: route) }
        }
        return endpoint
    }

    /// A server only its own network reaches keeps the address it was found
    /// at; one signed in to at its public address takes Me again once back there.
    private func routeChanged(_ change: ServerRoute.Change, of route: ServerRoute) async {
        guard let endpoint, endpoint.route === route else { return }
        routeRevision += 1
        switch change {
        case .moved(let address): store.serverKey?.address = address
        case .local: break
        case .returned: await reload()
        }
    }

    /// The key a first handshake was trusted with must be the one the
    /// server signed in at says it has; otherwise its token is signed out.
    func verifyKey(_ endpoint: ServerEndpoint, _ result: Components.Schemas.SignInResult) async throws {
        guard let pin = endpoint.route.pin, result.me.serverKey?.spkiSha256 != pin else { return }
        _ = try? await endpoint.client(token: result.token, transport: transport).signOut().noContent
        throw AppError.keyChanged(endpoint.display)
    }

    /// What a sign-in keeps of the server's key, for `endpoint`'s route from now on.
    func keepKey(of endpoint: ServerEndpoint, _ key: Components.Schemas.ServerKey?) {
        store.serverKey = key.map {
            ServerPin(serverId: $0.serverId, spkiSha256: $0.spkiSha256, address: endpoint.baseURL)
        }
        if let key { endpoint.route.adopt(pin: key.spkiSha256, serverId: key.serverId) }
        if endpoint.route.pinned { store.insecureServers.remove(endpoint.baseURL) }
        prepare(endpoint)
    }

    /// For a session signed in before its server had a key: the first Me
    /// that carries one keeps it, and a plain http session moves
    /// to TLS with it, its opt-in no longer needed.
    func keepKey(_ key: Components.Schemas.ServerKey?) {
        guard let key, let endpoint, store.token != nil, store.server == endpoint.baseURL, store.serverKey == nil
        else { return }
        store.serverKey = ServerPin(serverId: key.serverId, spkiSha256: key.spkiSha256, address: endpoint.baseURL)
        endpoint.route.adopt(pin: key.spkiSha256, serverId: key.serverId)
        if endpoint.route.pinned { store.insecureServers.remove(endpoint.baseURL) }
        routeRevision += 1
    }

    func keepTimeZone(_ zone: String?) {
        store.serverTimeZone = zone
        Calendar.stationZone = zone
    }

    private func name(of server: URL?) -> String {
        guard let server else { return Self.productName }
        return serverNames[server] ?? (server == store.server ? store.serverName : nil) ?? Self.productName
    }
}
