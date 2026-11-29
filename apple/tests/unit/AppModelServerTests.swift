import Foundation
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class AppModelServerTests: XCTestCase {
    var store: MemoryCredentialStore!
    var transport: RoutingTransport!
    var model: AppModel!

    override func setUp() async throws {
        store = MemoryCredentialStore()
        transport = RoutingTransport([
            "GET /health": (.ok, ServerNameTests.health("Home Media")),
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
        ])
        model = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, replicaDirectory: Fixtures.replicas)
    }

    /// Every request so far, as `GET https://host/api/v2/health`.
    private var asked: [String] {
        transport.sent.map { "\($0.method.rawValue) \($0.baseURL.absoluteString)\($0.path)" }
    }

    /// Makes every request over a scheme fail as the connection would.
    private func fail(https: URLError.Code? = nil, http: URLError.Code? = nil) {
        transport.hold = { sent in
            if let code = sent.baseURL.scheme == "https" ? https : http { throw URLError(code) }
        }
    }

    private func signIn(at server: String) async throws {
        try await model.signIn(server: server, email: "a@example.test", password: "secret")
    }

    func testATypedHostIsAskedForItsHealthOverHTTPSOnly() async throws {
        let server = try await model.check("media.example.com")
        XCTAssertEqual(server.baseURL.absoluteString, "https://media.example.com")
        XCTAssertEqual(asked, ["GET https://media.example.com/api/v2/health"])
        XCTAssertFalse(model.needsOptIn(server))
        XCTAssertEqual(model.serverName(at: server), "Home Media")
    }

    func testAPublicHostThatFailsOverHTTPSStopsWithItsOwnReason() async {
        let host = "media.example.com"
        let kinds: [(URLError.Code, AppError)] = [
            (.cannotFindHost, .notFound(host)), (.dnsLookupFailed, .notFound(host)),
            (.cannotConnectToHost, .notAnswering(host)), (.timedOut, .notAnswering(host)),
            (.notConnectedToInternet, .notAnswering(host)), (.networkConnectionLost, .notAnswering(host)),
            (.serverCertificateUntrusted, .badCertificate(host)), (.serverCertificateHasBadDate, .badCertificate(host)),
            (.serverCertificateHasUnknownRoot, .badCertificate(host)),
            (.serverCertificateNotYetValid, .badCertificate(host)), (.secureConnectionFailed, .notRabbitEars(host)),
        ]
        for (code, want) in kinds {
            fail(https: code)
            await assertThrows(want) { _ = try await self.model.check(host) }
        }
        transport.hold = nil
        let answers: [(HTTPResponse.Status, String)] = [
            (.notFound, "<html></html>"), (.ok, "<html></html>"), (.ok, #"{"status":"ok"}"#),
        ]
        for answer in answers {
            transport.routes["GET /health"] = answer
            await assertThrows(.notRabbitEars(host)) { _ = try await self.model.check(host) }
        }
        XCTAssertEqual(Set(asked), ["GET https://media.example.com/api/v2/health"])
    }

    func testALocalHostThatFailsOverHTTPSIsAskedOverPlainHTTPOnTheServersOwnPort() async throws {
        let failures: [URLError.Code] = [
            .cannotConnectToHost, .timedOut, .serverCertificateUntrusted, .secureConnectionFailed,
        ]
        for code in failures {
            try await setUp()
            fail(https: code)
            let server = try await model.check("nas.local")
            XCTAssertEqual(server.baseURL.absoluteString, "http://nas.local:8477")
            XCTAssertEqual(
                asked, ["GET https://nas.local/api/v2/health", "GET http://nas.local:8477/api/v2/health"])
            XCTAssertTrue(model.needsOptIn(server))
            XCTAssertEqual(model.serverName(at: server), "Home Media")
        }
        try await setUp()
        transport.respond = { $0.baseURL.scheme == "https" ? (.ok, "<html></html>") : nil }
        let server = try await model.check("192.168.1.20")
        XCTAssertEqual(server.baseURL.absoluteString, "http://192.168.1.20:8477")
    }

    func testALocalHostThatCannotBeFoundIsNotAskedOverPlainHTTP() async {
        fail(https: .cannotFindHost)
        await assertThrows(.notFound("nas.local")) { _ = try await self.model.check("nas.local") }
        XCTAssertEqual(asked, ["GET https://nas.local/api/v2/health"])
    }

    func testALocalHostThatAnswersNeitherWaySaysWhyHTTPSFailed() async {
        fail(https: .serverCertificateUntrusted, http: .cannotConnectToHost)
        await assertThrows(.badCertificate("nas.local")) { _ = try await self.model.check("nas.local") }
        XCTAssertEqual(asked, ["GET https://nas.local/api/v2/health", "GET http://nas.local:8477/api/v2/health"])
    }

    func testATypedPortIsTriedOverHTTPSThenOverPlainHTTPOnThatPort() async throws {
        let secure = try await model.check("media.example.com:8443")
        XCTAssertEqual(secure.baseURL.absoluteString, "https://media.example.com:8443")
        try await setUp()
        fail(https: .secureConnectionFailed)
        let local = try await model.check("192.168.1.20:9000")
        XCTAssertEqual(local.baseURL.absoluteString, "http://192.168.1.20:9000")
        let web = try await model.check("nas.local:80")
        XCTAssertEqual(web.baseURL.absoluteString, "http://nas.local:80")
        await assertThrows(.notRabbitEars("media.example.com:8443")) {
            _ = try await self.model.check("media.example.com:8443")
        }
        XCTAssertEqual(
            asked,
            [
                "GET https://192.168.1.20:9000/api/v2/health", "GET http://192.168.1.20:9000/api/v2/health",
                "GET https://nas.local:80/api/v2/health", "GET http://nas.local:80/api/v2/health",
                "GET https://media.example.com:8443/api/v2/health",
            ])
    }

    func testASchemeOrPathIsDroppedBeforeTheCheck() async throws {
        let server = try await model.check(" http://Media.Example.com/join/7KQ4-MNP2 ")
        XCTAssertEqual(server.baseURL.absoluteString, "https://media.example.com")
        XCTAssertEqual(asked, ["GET https://media.example.com/api/v2/health"])
        await assertThrows(.badServer) { _ = try await self.model.check("my server") }
        XCTAssertEqual(asked.count, 1)
    }

    func testNothingButTheCheckIsSentBeforeAnAddressAnswersAndPlainHTTPIsAgreedTo() async throws {
        fail(https: .cannotConnectToHost)
        let refusals: [(String, AppError)] = [
            ("media.example.com", .notAnswering("media.example.com")), ("nas.local", .insecureServer),
        ]
        for (server, want) in refusals {
            await assertThrows(want) { try await self.signIn(at: server) }
            await assertThrows(want) { _ = try await self.model.joinPreview(server: server, code: "7KQ4-MNP2") }
            await assertThrows(want) {
                try await self.model.acceptJoin(server: server, code: "7KQ4-MNP2", name: "A", password: "p")
            }
        }
        let plain = try await model.check("nas.local")
        let link = DeviceLink(id: 1, code: "7KQ4MN", link: "", expiresAt: Date(), pollToken: "p")
        await assertThrows(.insecureServer) { _ = try await self.model.requestLink(server: plain) }
        await assertThrows(.insecureServer) { _ = try await self.model.pollLink(link, server: plain) }
        XCTAssertTrue(transport.sent.allSatisfy { $0.method == .get && $0.path == "/health" }, "\(asked)")
        XCTAssertNil(store.server)
        XCTAssertNil(store.token)
    }

    func testAgreeingToPlainHTTPIsRememberedForThatServerOnly() async throws {
        XCTAssertTrue(model.serverEncrypted)
        fail(https: .cannotConnectToHost)
        let server = try await model.check("nas.local")
        model.connectUnencrypted(to: server)
        XCTAssertFalse(model.needsOptIn(server))
        XCTAssertEqual(store.insecureServers, [server.baseURL])
        try await signIn(at: "nas.local")
        XCTAssertEqual(store.server?.absoluteString, "http://nas.local:8477")
        XCTAssertEqual(asked.first { $0.hasPrefix("POST") }, "POST http://nas.local:8477/api/v2/auth/sign-in")
        XCTAssertFalse(model.serverEncrypted)

        let other = try await model.check("192.168.1.31")
        XCTAssertTrue(model.needsOptIn(other))
        transport.hold = nil
        try await signIn(at: "media.example.com")
        XCTAssertTrue(model.serverEncrypted)
        let later = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, replicaDirectory: Fixtures.replicas)
        XCTAssertFalse(later.needsOptIn(server))
    }

    func testTheDeviceKeepsTheServersAgreedTo() throws {
        let suite = "insecure-servers-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try XCTUnwrap(URL(string: "http://nas.local:8477"))
        XCTAssertEqual(KeychainCredentialStore(defaults: defaults).insecureServers, [])
        KeychainCredentialStore(defaults: defaults).insecureServers = [server]
        XCTAssertEqual(KeychainCredentialStore(defaults: defaults).insecureServers, [server])
    }

    func testADeviceThatSignedInOverPlainHTTPAtHomeIsNotAsked() async throws {
        store.server = URL(string: "http://nas.local:8477")
        fail(https: .cannotConnectToHost)
        XCTAssertEqual(model.lastServer, "nas.local")
        XCTAssertFalse(model.serverEncrypted)
        let server = try await model.check(model.lastServer)
        XCTAssertEqual(server.baseURL, store.server)
        XCTAssertFalse(model.needsOptIn(server))
        try await signIn(at: model.lastServer)
        XCTAssertEqual(store.token, "tok-1")
        XCTAssertEqual(store.insecureServers, [])
    }

    func testAServerSignedInAtOverHTTPSIsNeverAskedOverPlainHTTP() async {
        store.server = URL(string: "https://nas.local")
        fail(https: .cannotConnectToHost)
        await assertThrows(.notAnswering("nas.local")) { _ = try await self.model.check("nas.local") }
        XCTAssertEqual(asked, ["GET https://nas.local/api/v2/health"])
    }

    func testAFoundServerIsCheckedAndAskedAboutLikeATypedOne() async throws {
        let found = FoundServer(name: "Den", endpoint: ServerEndpoint(userInput: "192.168.1.31")!.plain)
        fail(https: .cannotConnectToHost)
        let server = try await model.check(found.endpoint.display)
        XCTAssertEqual(server, found.endpoint)
        XCTAssertEqual(asked.first, "GET https://192.168.1.31/api/v2/health")
        XCTAssertTrue(model.needsOptIn(server))
    }

    func testACheckGivesUpOnAnAddressThatNeverAnswers() async {
        model.checkTimeout = .milliseconds(50)
        transport.hold = { _ in try await Task.sleep(for: .seconds(60)) }
        await assertThrows(.notAnswering("media.example.com")) { _ = try await self.model.check("media.example.com") }
    }

    func testACheckedAddressIsNotAskedAgainBeforeSigningIn() async throws {
        _ = try await model.check("media.example.com")
        _ = try await model.check("https://media.example.com/")
        try await signIn(at: "media.example.com")
        XCTAssertEqual(
            Array(asked.prefix(2)),
            ["GET https://media.example.com/api/v2/health", "POST https://media.example.com/api/v2/auth/sign-in"])
        XCTAssertEqual(store.server?.absoluteString, "https://media.example.com")
    }

    func testTheAddressAsShownLeadsBackToTheServerItWasCheckedAs() async throws {
        fail(https: .secureConnectionFailed)
        let server = try await model.check("192.168.1.20:8477")
        XCTAssertEqual(server.display, "192.168.1.20")
        model.connectUnencrypted(to: server)
        try await signIn(at: server.display)
        XCTAssertEqual(store.server, server.baseURL)
        XCTAssertFalse(asked.contains("GET https://192.168.1.20/api/v2/health"))
    }

    func testEachFailureNamesTheHostAndSaysWhatToDo() {
        #if os(tvOS)
            let device = "TV"
        #else
            let device = "device"
        #endif
        let sentences: [(AppError, String)] = [
            (.notFound("medja.example.com"), "Can't find medja.example.com. Check the spelling."),
            (
                .notAnswering("media.example.com"),
                "media.example.com isn't answering. Check that the server is running and that this \(device) is online."
            ),
            (
                .badCertificate("media.example.com"),
                "The security certificate for media.example.com isn't valid, so this connection can't be trusted. "
                    + "Nothing was sent."
            ),
            (
                .notRabbitEars("media.example.com"),
                "Something answered at media.example.com, but it isn't a Rabbit Ears server."
            ),
            (.badServer, "Enter a server address, such as media.example.com."),
            (.insecureServer, "This connection isn't encrypted."),
        ]
        for (error, sentence) in sentences { XCTAssertEqual(error.localizedDescription, sentence) }
    }
}
