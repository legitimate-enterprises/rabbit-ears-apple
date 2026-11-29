import Foundation
import XCTest

@testable import RabbitEarsKit

@MainActor
final class ServerCheckTests: XCTestCase {
    var store: MemoryCredentialStore!
    var transport: RoutingTransport!
    var model: AppModel!
    var field: ServerCheck!

    override func setUp() async throws {
        store = MemoryCredentialStore()
        transport = RoutingTransport(["GET /health": (.ok, ServerNameTests.health("Home Media"))])
        model = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, replicaDirectory: Fixtures.replicas)
        field = ServerCheck()
    }

    private func refuseHTTPS() {
        transport.hold = { if $0.baseURL.scheme == "https" { throw URLError(.cannotConnectToHost) } }
    }

    func testACheckThatPassesTidiesTheFieldAndGivesTheServer() async {
        XCTAssertEqual(field.state, .idle)
        await field.run(with: model)
        XCTAssertEqual(field.state, .idle)
        XCTAssertTrue(transport.sent.isEmpty)

        field.text = " HTTP://Media.Example.com:443/join/7KQ4-MNP2 "
        await field.run(with: model)
        XCTAssertEqual(field.text, "media.example.com")
        XCTAssertEqual(field.server?.baseURL.absoluteString, "https://media.example.com")
        XCTAssertEqual(field.state, .found(ServerEndpoint(userInput: "media.example.com")!))
        XCTAssertNil(field.asking)
    }

    func testPlainHTTPWaitsForAYesThatTheDeviceRemembers() async {
        refuseHTTPS()
        field.text = "192.168.1.20:8477"
        await field.run(with: model)
        let plain = ServerEndpoint(userInput: "192.168.1.20")!.plain
        XCTAssertEqual(field.state, .asking(plain))
        XCTAssertEqual(field.asking, plain)
        XCTAssertNil(field.server)
        XCTAssertEqual(field.text, "192.168.1.20")

        field.decline()
        XCTAssertEqual(field.state, .idle)
        XCTAssertEqual(store.insecureServers, [])

        await field.run(with: model)
        field.connectUnencrypted(with: model)
        XCTAssertEqual(field.state, .found(plain))
        XCTAssertEqual(store.insecureServers, [plain.baseURL])

        let again = ServerCheck()
        again.text = "192.168.1.20"
        await again.run(with: model)
        XCTAssertEqual(again.state, .found(plain))
    }

    func testAFailureStaysUntilTheFieldIsEditedOrTriedAgain() async {
        transport.hold = { _ in throw URLError(.cannotConnectToHost) }
        field.text = "media.example.com"
        await field.run(with: model)
        XCTAssertEqual(field.state, .failed(.notAnswering("media.example.com")))
        XCTAssertEqual(field.text, "media.example.com")
        await field.run(with: model)
        XCTAssertEqual(transport.sent.count, 1)

        field.text = "media.example.co"
        XCTAssertEqual(field.state, .idle)
        field.text = "my server"
        await field.run(with: model)
        XCTAssertEqual(field.state, .failed(.badServer))

        field.text = "media.example.com"
        await field.run(with: model)
        XCTAssertEqual(transport.sent.count, 2)
        transport.hold = nil
        await field.retry(with: model)
        XCTAssertEqual(field.server?.display, "media.example.com")
    }

    func testOnlyAnAddressThatIsNotAnsweringIsTriedAgain() async {
        let host = "media.example.com"
        let kinds: [(URLError.Code, Bool)] = [
            (.cannotConnectToHost, true), (.cannotFindHost, false), (.serverCertificateUntrusted, false),
            (.secureConnectionFailed, false),
        ]
        for (code, retryable) in kinds {
            field = ServerCheck()
            transport.hold = { _ in throw URLError(code) }
            field.text = host
            XCTAssertFalse(field.retryable)
            await field.run(with: model)
            XCTAssertEqual(field.retryable, retryable, "\(field.state)")
        }
        field.text = "my server"
        await field.run(with: model)
        XCTAssertEqual(field.state, .failed(.badServer))
        XCTAssertFalse(field.retryable)
    }

    func testAnEditMadeDuringACheckDropsItsAnswer() async {
        transport.hold = { _ in try await Task.sleep(for: .milliseconds(50)) }
        field.text = "media.example.com"
        let check = Task { [field, model] in await field!.run(with: model!) }
        for _ in 0..<200 where field.state != .checking { try? await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(field.state, .checking)
        field.text = "media.example.co"
        await check.value
        XCTAssertEqual(field.state, .idle)
        XCTAssertEqual(field.text, "media.example.co")
    }
}
