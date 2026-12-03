import Foundation
import XCTest

@testable import RabbitEarsKit

/// A server's public address, as its Health names it.
extension AppModelServerTests {
    /// The found server at 192.168.1.31 answers only plain http and names `publicUrl`; the
    /// public address answers https as `secure` says.
    private func found(publicUrl: String, secure: Bool = true) {
        transport.hold = { sent in
            if sent.baseURL.host() == "192.168.1.31", sent.baseURL.scheme == "https" {
                throw URLError(.cannotConnectToHost)
            }
            if sent.baseURL.host() == "media.example.com", !secure { throw URLError(.serverCertificateUntrusted) }
        }
        transport.respond = { sent in
            guard sent.path == "/health", sent.baseURL.host() == "192.168.1.31" else { return nil }
            return (
                .ok,
                #"{"status":"ok","version":"0.28.0","setupRequired":false,"passwordReset":false,"#
                    + #""publicUrl":"\#(publicUrl)"}"#
            )
        }
    }

    func testAFoundServerIsReachedAtItsPublicHTTPSAddressOnceThatAnswersItsOwnCheck() async throws {
        found(publicUrl: "https://media.example.com")
        let server = try await model.check("192.168.1.31")
        XCTAssertEqual(server.baseURL.absoluteString, "https://media.example.com")
        XCTAssertEqual(server.display, "media.example.com")
        XCTAssertFalse(model.needsOptIn(server))
        XCTAssertEqual(
            asked,
            [
                "GET https://192.168.1.31/api/v2/health", "GET http://192.168.1.31:8477/api/v2/health",
                "GET https://media.example.com/api/v2/health",
            ])
        try await signIn(at: server.display)
        let after = asked.dropFirst(3)
        XCTAssertEqual(after.first, "POST https://media.example.com/api/v2/auth/sign-in")
        XCTAssertTrue(after.allSatisfy { $0.contains(" https://media.example.com/") }, "\(after)")
        XCTAssertEqual(store.server?.absoluteString, "https://media.example.com")
        XCTAssertTrue(model.serverEncrypted)
    }

    func testAFoundServerWhosePublicAddressFailsItsCheckStaysWhereItWasFoundAndAsks() async throws {
        found(publicUrl: "https://media.example.com", secure: false)
        let server = try await model.check("192.168.1.31")
        XCTAssertEqual(server.baseURL.absoluteString, "http://192.168.1.31:8477")
        XCTAssertTrue(model.needsOptIn(server))
        await assertThrows(.insecureServer) { try await self.signIn(at: "192.168.1.31") }
        XCTAssertTrue(transport.sent.allSatisfy { $0.method == .get && $0.path == "/health" }, "\(asked)")
        XCTAssertEqual(model.publicAddress(of: server)?.absoluteString, "https://media.example.com", "still shown")
    }

    func testAPlainHTTPPublicAddressIsNeitherAskedNorMovedTo() async throws {
        found(publicUrl: "http://media.example.com")
        let server = try await model.check("192.168.1.31")
        XCTAssertEqual(server.baseURL.absoluteString, "http://192.168.1.31:8477")
        XCTAssertFalse(asked.contains { $0.contains("media.example.com") }, "\(asked)")
    }

    func testADeviceSignedInOverPlainHTTPAtHomeStaysThereWhateverItsServerNames() async {
        store.server = URL(string: "http://192.168.1.31:8477")
        store.token = "old"
        found(publicUrl: "https://media.example.com")
        await model.restore()
        await model.learnName(ServerEndpoint(baseURL: store.server!))
        XCTAssertEqual(model.endpoint?.baseURL.absoluteString, "http://192.168.1.31:8477")
        XCTAssertEqual(store.server?.absoluteString, "http://192.168.1.31:8477")
        XCTAssertFalse(asked.contains { $0.contains("media.example.com") }, "\(asked)")
    }
}
