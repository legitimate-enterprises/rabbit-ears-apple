import Foundation
import Network
import OpenAPIRuntime
import RabbitEarsAPI
import Security
import XCTest

@testable import RabbitEarsKit

/// A TLS server on 127.0.0.1 presenting a fixture's certificate, which
/// answers every request with Health and closes the connection, so each
/// request makes a handshake of its own.
final class LoopbackTLSServer: @unchecked Sendable {
    let listener: NWListener
    let port: Int
    private let queue = DispatchQueue(label: "loopback-tls")

    init(_ fixture: TLSFixture) async throws {
        var items: CFArray?
        let options: [String: Any] = [
            kSecImportExportPassphrase as String: "test", kSecImportToMemoryOnly as String: true,
        ]
        let status = SecPKCS12Import(fixture.pkcs12 as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess, let item = (items as? [[String: Any]])?.first,
            let found = item[kSecImportItemIdentity as String]
        else { throw URLError(.cannotLoadFromNetwork) }
        // swiftlint:disable:next force_cast
        let identity = found as! SecIdentity
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity)!)
        let parameters = NWParameters(tls: tls)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let queue = queue
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Self.answer(connection, received: Data())
        }
        let (ready, readied) = AsyncStream.makeStream(of: Void.self)
        listener.stateUpdateHandler = { if case .ready = $0 { readied.yield() } }
        listener.start(queue: queue)
        for await _ in ready { break }
        port = Int(listener.port?.rawValue ?? 0)
    }

    deinit { listener.cancel() }

    private static func answer(_ connection: NWConnection, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            let received = received + (data ?? Data())
            guard error == nil, !done else { return connection.cancel() }
            guard received.range(of: Data("\r\n\r\n".utf8)) != nil else {
                return answer(connection, received: received)
            }
            let body = KeyFixture.health(KeyFixture.serverId)
            let head =
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n"
                + "Connection: close\r\n\r\n"
            connection.send(
                content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

final class ServerTrustTests: XCTestCase {
    func testThePinIsTheSPKIHashOfEachKeyTypeAsTheServerComputesIt() {
        for fixture in TLSFixture.allCases {
            XCTAssertEqual(ServerTrust.spkiSha256(certificate: fixture.certificate), fixture.pin, "\(fixture)")
        }
        XCTAssertNil(ServerTrust.spkiSha256(certificate: Data([0x30, 0x03, 0x02, 0x01])))
        XCTAssertNil(ServerTrust.spkiSha256(certificate: TLSFixture.p521.certificate.prefix(120)))
    }

    func testOnlyAPinnedAddressIsDecidedAndOnlyItsPinIsTrusted() throws {
        let trust = ServerTrust()
        let lan = try XCTUnwrap(URL(string: "https://192.168.1.20:8477"))
        trust.pin(KeyFixture.pin, at: lan)
        XCTAssertEqual(trust.decide(host: "192.168.1.20", port: 8477, spkiSha256: KeyFixture.pin), .trust)
        XCTAssertEqual(trust.refusals(at: lan), 0)
        XCTAssertEqual(trust.decide(host: "192.168.1.20", port: 8477, spkiSha256: KeyFixture.otherPin), .refuse)
        XCTAssertEqual(trust.decide(host: "192.168.1.20", port: 8477, spkiSha256: nil), .refuse)
        XCTAssertEqual(trust.refusals(at: lan), 2)
        // Another port of the same host, and a public address, are the system's to judge.
        XCTAssertEqual(trust.decide(host: "192.168.1.20", port: 443, spkiSha256: KeyFixture.otherPin), .systemDefault)
        XCTAssertEqual(trust.decide(host: "media.example.com", port: 443, spkiSha256: KeyFixture.pin), .systemDefault)
    }

    func testARealHandshakeWithAnRSAKeyReportsItAndTheAppSessionTrustsOnlyItsPin() async throws {
        try await handshake(.rsa2048, wrongPin: KeyFixture.pin)
    }

    /// The server's own key type. Apple's TLS 1.3 client offers no
    /// ecdsa_secp521r1_sha512 signature scheme, so no handshake with a P-521
    /// certificate completes; once one does, this key type joins the test above.
    func testAP521KeyFailsTheHandshake() async throws {
        let server = try await LoopbackTLSServer(.p521)
        do {
            _ = try await TLSProbe.presentedKey(host: "127.0.0.1", port: server.port)
            XCTFail("a P-521 handshake completed")
        } catch {}
    }

    /// The probe, then the app's own session and route against a real TLS
    /// server: the pin lets the call through, another pin refuses the handshake.
    private func handshake(_ fixture: TLSFixture, wrongPin: String) async throws {
        let right = try await LoopbackTLSServer(fixture)
        let presented = try await TLSProbe.presentedKey(host: "127.0.0.1", port: right.port)
        XCTAssertEqual(presented, fixture.pin)
        let endpoint = ServerEndpoint(baseURL: URL(string: "http://127.0.0.1:\(right.port)")!)
        endpoint.route.adopt(pin: fixture.pin, serverId: nil)
        let health = try await endpoint.client(token: "t").getHealth().ok.body.json
        XCTAssertEqual(health.serverId, KeyFixture.serverId)

        let wrong = try await LoopbackTLSServer(fixture)
        let other = ServerEndpoint(baseURL: URL(string: "http://127.0.0.1:\(wrong.port)")!)
        other.route.adopt(pin: wrongPin, serverId: nil)
        do {
            _ = try await other.client(token: "t").getHealth().ok
            XCTFail("trusted another key")
        } catch {
            let inner = (error as? ClientError)?.underlyingError ?? error
            XCTAssertEqual((inner as? URLError)?.code, .serverCertificateUntrusted)
        }
        XCTAssertEqual(ServerTrust.shared.refusals(at: other.route.apiBase), 1)
    }
}
