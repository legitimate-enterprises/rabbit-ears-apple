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

    /// Whether the server this device signs in at is reached over https; one
    /// agreed to over plain http is marked Not encrypted wherever it shows.
    public var serverEncrypted: Bool { (endpoint?.baseURL ?? store.server)?.scheme != "http" }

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
    /// A host on the local network that https found but got no Health from
    /// is then asked over plain http, unless this device last signed in to
    /// it over https; one that answers there and names an https public
    /// address is reached at that address once its own Health answers over
    /// https. Throws why https failed.
    public func check(_ address: String) async throws -> ServerEndpoint {
        guard let secure = ServerEndpoint(userInput: address) else { throw AppError.badServer }
        if let answered = checked[secure] { return answered }
        var answered = secure
        do {
            try await health(secure)
        } catch {
            let signedInSecurely = store.server?.scheme == "https" && store.server?.host() == secure.baseURL.host()
            guard secure.isLocalNetwork, error as? AppError != .notFound(secure.display), !signedInSecurely,
                (try? await health(secure.plain)) != nil
            else { throw error }
            answered = await verifiedPublic(of: secure.plain) ?? secure.plain
        }
        checked[secure] = answered
        // What the field shows afterwards hides the server's own port, and must lead back here.
        if let shown = ServerEndpoint(userInput: answered.display) { checked[shown] = checked[shown] ?? answered }
        return answered
    }

    /// Where `server` said it is reached from outside its network, whether
    /// or not that answers from here: the address to show a person.
    public func publicAddress(of server: ServerEndpoint) -> URL? { publicURLs[server.baseURL] }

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

    /// Asks `server` for its Health, waiting `checkTimeout`, and keeps the
    /// name and public address it gives. Throws why none came, as `AppError.unchecked`.
    private func health(_ server: ServerEndpoint) async throws {
        let client = server.client(token: nil, transport: transport)
        let health: Components.Schemas.Health
        do {
            health = try await withThrowingTaskGroup(of: Components.Schemas.Health.self) { [checkTimeout] group in
                defer { group.cancelAll() }
                group.addTask { try await client.getHealth().ok.body.json }
                group.addTask {
                    try await Task.sleep(for: checkTimeout)
                    throw URLError(.timedOut)
                }
                return try await group.next()!
            }
        } catch {
            throw AppError.unchecked(error, host: server.display)
        }
        if server.baseURL == store.server { keepTimeZone(health.timeZone) }
        publicURLs[server.baseURL] = health.publicUrl.flatMap(URL.init(string:)).flatMap {
            ["http", "https"].contains($0.scheme) && $0.host() != nil ? $0 : nil
        }
        guard let name = health.serverName, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        serverNames[server.baseURL] = name
        if server.baseURL == store.server { store.serverName = name }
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
