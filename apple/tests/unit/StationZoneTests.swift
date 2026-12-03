import Foundation
import XCTest

@testable import RabbitEarsKit

/// Station days and hours are the server's, read in the zone its Health
/// last named, kept here for a launch offline.
@MainActor
final class StationZoneTests: XCTestCase {
    var store: MemoryCredentialStore!
    var transport: RoutingTransport!

    override func setUp() {
        store = MemoryCredentialStore()
        transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn), "GET /me": (.ok, Fixtures.me),
            "GET /health": (.ok, Self.health("Pacific/Honolulu")),
        ])
    }

    override func tearDown() { Calendar.stationZone = nil }

    static func health(_ zone: String?) -> String {
        let field = zone.map { #","timeZone":"\#($0)""# } ?? ""
        return #"{"status":"ok","version":"1.0.0","setupRequired":false,"passwordReset":false\#(field)}"#
    }

    private func model() -> AppModel {
        AppModel(store: store, deviceName: "Test Mac", transport: transport, replicaDirectory: Fixtures.replicas)
    }

    func testTheServersZoneIsKeptAndReadUntilItNamesNone() async throws {
        let model = model()
        try await model.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        for _ in 0..<200 where store.serverTimeZone == nil { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.serverTimeZone, "Pacific/Honolulu")
        XCTAssertEqual(Calendar.station.timeZone.identifier, "Pacific/Honolulu")

        transport.failure = URLError(.notConnectedToInternet)
        await model.learnName(ServerEndpoint(userInput: "rabbit.local")!)
        XCTAssertEqual(Calendar.station.timeZone.identifier, "Pacific/Honolulu", "silence keeps it")

        transport.failure = nil
        transport.routes["GET /health"] = (.ok, Self.health(nil))
        await model.learnName(ServerEndpoint(userInput: "rabbit.local")!)
        XCTAssertNil(store.serverTimeZone)
        XCTAssertEqual(Calendar.station.timeZone, .current)
    }

    func testALaunchReadsTheKeptZoneWithoutTheServer() {
        store.server = URL(string: "http://rabbit.local:8477")
        store.serverTimeZone = "Asia/Kolkata"
        _ = model()
        XCTAssertEqual(Calendar.station.timeZone.identifier, "Asia/Kolkata")
    }
}
