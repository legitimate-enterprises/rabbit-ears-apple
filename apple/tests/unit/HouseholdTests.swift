import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension Fixtures {
    /// An account in `households` households, `present` as an adult only visiting.
    static func shared(_ json: String, households: Int = 2, present: Bool = false) -> String {
        json.replacingOccurrences(
            of: #""pending":false"#, with: #""pending":false,"households":\#(households),"present":\#(present)"#)
    }
}

@MainActor
final class OwnProfileTests: XCTestCase {
    var transport: RoutingTransport!
    var app: AppModel!

    override func setUp() async throws {
        transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
        ])
        app = AppModel(
            store: MemoryCredentialStore(), deviceName: "Mac", transport: transport, replicaDirectory: Fixtures.replicas
        )
        try await app.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
    }

    func testAnAdultOfTheHouseholdSetsAndRemovesTheirOwnPin() async throws {
        transport.routes["PUT /profiles/\(UID.n(1))/pin"] = (.noContent, "")
        transport.routes["DELETE /profiles/\(UID.n(1))/pin"] = (.noContent, "")
        XCTAssertTrue(app.setsOwnPin)
        try await app.setOwnPin("2468")
        XCTAssertEqual(transport.json(.put, "/profiles/\(UID.n(1))/pin")?["pin"] as? String, "2468")
        try await app.setOwnPin(nil)
        XCTAssertEqual(transport.paths(.delete), ["/profiles/\(UID.n(1))/pin"])
        XCTAssertEqual(transport.paths(.get).filter { $0 == "/me" }.count, 2, "each change reads the profiles again")
        transport.routes["PUT /profiles/\(UID.n(1))/pin"] = (.badRequest, Fixtures.error("bad_request", "Nope."))
        do {
            try await app.setOwnPin("1357")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AppError, .server("Nope."))
        }
    }

    func testAKidSetsNoPinHere() async throws {
        transport.routes["POST /profiles/\(UID.n(2))/unlock"] = (.noContent, "")
        try await app.choose(try XCTUnwrap(app.profiles.last), pin: "1234")
        XCTAssertFalse(app.setsOwnPin)
        XCTAssertFalse(app.visiting)
    }

    func testAVisitingAdultOnlyLeaves() async throws {
        let jo = Fixtures.shared(Fixtures.account(1, "Jo"), present: true)
        let visiting = Fixtures.me.replacingOccurrences(
            of: #""account":\#(Fixtures.adult)"#, with: #""account":\#(jo)"#
        )
        .replacingOccurrences(of: #""profiles":[\#(Fixtures.adult),"#, with: #""profiles":[\#(jo),"#)
        transport.routes["GET /me"] = (.ok, visiting)
        await app.reload()
        XCTAssertTrue(app.visiting)
        XCTAssertFalse(app.setsOwnPin)
    }

    func testLeavingOnTheVisitorsOwnDeviceSignsItOut() async throws {
        transport.routes["DELETE /profiles/\(UID.n(1))"] = (.noContent, "")
        try await app.leaveHousehold()
        XCTAssertEqual(transport.paths(.delete), ["/profiles/\(UID.n(1))"])
        XCTAssertEqual(app.phase, .signedOut, "the server signs the visitor's own devices there out")
    }

    func testLeavingOnAnotherAdultsDeviceGoesBackToWhoIsWatching() async throws {
        transport.routes["POST /profiles/\(UID.n(5))/unlock"] = (.noContent, "")
        transport.routes["DELETE /profiles/\(UID.n(5))"] = (.noContent, "")
        transport.routes["POST /me/lock"] = (.noContent, "")
        let jo = Fixtures.shared(Fixtures.account(5, "Jo"), present: true)
        transport.routes["GET /me"] = (
            .ok, Fixtures.me.replacingOccurrences(of: #"\#(Fixtures.kid)]"#, with: #"\#(Fixtures.kid),\#(jo)]"#)
        )
        await app.reload()
        try await app.choose(Fixtures.decode(jo, as: Account.self))
        try await app.leaveHousehold()
        XCTAssertEqual(transport.paths(.delete), ["/profiles/\(UID.n(5))"])
        XCTAssertEqual(app.phase, .choosingProfile)
        XCTAssertEqual(transport.paths(.post).last, "/me/lock")
    }

    func testAProfileWearsTheServersColor() throws {
        let colored = Fixtures.kid.replacingOccurrences(
            of: #""filterMode""#, with: ##""color":"#2E6B5B","filterMode""##)
        XCTAssertEqual(Fixtures.decode(colored, as: Account.self).rgb, 0x2E6B5B)
        XCTAssertEqual(Fixtures.decode(Fixtures.kid, as: Account.self).rgb, 0x3C4170, "none wears the first")
        XCTAssertEqual(
            ProfilePalette.colors,
            ["#3C4170", "#2E6B5B", "#6B3A2E", "#5B4A8A", "#8A5A2B", "#2E5B8A", "#6B2E5A", "#4A6B2E"])
        XCTAssertEqual(ProfilePalette.placeholder(9), 0x2E6B5B)
        let random = try XCTUnwrap(UID("0190a5b2-3c4d-7e5f-8a6b-7c8d9e0f1a03"))
        XCTAssertEqual(ProfilePalette.placeholder(random), 0x5B4A8A, "the id's last byte picks, as on the server")
        XCTAssertNil(ProfilePalette.rgb("blue"))
    }
}
