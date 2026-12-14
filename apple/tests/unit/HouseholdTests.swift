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
        XCTAssertEqual(app.phase, .signedOut, "the server signs the visitor’s own devices there out")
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
        XCTAssertEqual(ProfilePalette.placeholder(random), 0x5B4A8A, "the id’s last byte picks, as on the server")
        XCTAssertNil(ProfilePalette.rgb("blue"))
    }
}

/// Preferences' Household: who is in it, and the name its own adults change.
extension OwnProfileTests {
    private func reload(adding profiles: String, account: String = Fixtures.adult) async {
        let me = Fixtures.me.replacingOccurrences(of: #"\#(Fixtures.kid)]"#, with: #"\#(Fixtures.kid)\#(profiles)]"#)
            .replacingOccurrences(of: #""account":\#(Fixtures.adult)"#, with: #""account":\#(account)"#)
        transport.routes["GET /me"] = (.ok, me)
        await app.reload()
    }

    func testHouseholdListsItsOwnAdultsInvitedTooAndKidsNoneRevokedOrVisiting() async throws {
        let invited = Fixtures.account(3, "Cy").replacingOccurrences(of: #""pending":false"#, with: #""pending":true"#)
        let revoked = Fixtures.account(4, "Gone").replacingOccurrences(
            of: #""pending":false"#, with: #""pending":false,"revokedAt":"2026-02-01T00:00:00Z""#)
        let goneKid = Fixtures.account(6, "Old", kind: "kid").replacingOccurrences(
            of: #""pending":false"#, with: #""pending":false,"revokedAt":"2026-02-01T00:00:00Z""#)
        let visitor = Fixtures.shared(Fixtures.account(5, "Jo"), present: true)
        await reload(adding: ",\(invited),\(revoked),\(goneKid),\(visitor)")
        let page = try XCTUnwrap(app.householdPage)
        XCTAssertEqual(page.name, "Avery")
        XCTAssertEqual(page.adults.map(\.name), ["Avery", "Cy"])
        XCTAssertEqual(page.adults.map(\.pending), [false, true])
        XCTAssertEqual(page.kids.map(\.name), ["Robin"])
        XCTAssertTrue(page.manages)
    }

    func testAVisitingAdultSeesTheHouseholdButManagesNothing() async throws {
        let jo = Fixtures.shared(Fixtures.account(1, "Jo"), present: true)
        let me = Fixtures.me.replacingOccurrences(of: #""account":\#(Fixtures.adult)"#, with: #""account":\#(jo)"#)
            .replacingOccurrences(of: #""profiles":[\#(Fixtures.adult),"#, with: #""profiles":[\#(jo),"#)
        transport.routes["GET /me"] = (.ok, me)
        await app.reload()
        let page = try XCTUnwrap(app.householdPage)
        XCTAssertFalse(page.manages)
        XCTAssertEqual(page.adults.map(\.name), [], "the visitor is not of it")
        XCTAssertEqual(page.kids.map(\.name), ["Robin"])
    }

    func testAKidHasNoHouseholdPage() async throws {
        transport.routes["POST /profiles/\(UID.n(2))/unlock"] = (.noContent, "")
        try await app.choose(try XCTUnwrap(app.profiles.last), pin: "1234")
        XCTAssertNil(app.householdPage)
    }

    func testRenamingSendsTheNameTrimmedAndShowsTheServersEverywhere() async throws {
        transport.routes["PUT /household"] = (
            .ok,
            #"{"id":"\#(UID.n(1))","name":"The Den","adultId":"\#(UID.n(1))","#
                + #""createdAt":"2026-01-01T00:00:00Z","modifiedAt":"2026-03-01T00:00:00Z"}"#
        )
        try await app.renameHousehold("  The Den \n")
        XCTAssertEqual(transport.json(.put, "/household")?["name"] as? String, "The Den")
        XCTAssertEqual(app.householdName, "The Den")
        XCTAssertEqual(app.householdPage?.name, "The Den")
    }

    func testARenameRefusedSaysTheServersWordsAndKeepsTheName() async throws {
        transport.routes["PUT /household"] = (.badRequest, Fixtures.error("bad_request", "Name is required."))
        do {
            try await app.renameHousehold("   ")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AppError, .server("Name is required."))
        }
        XCTAssertEqual(app.householdName, "Avery")
    }

    func testHouseholdOnTheWebIsAtThePublicAddressElseTheOneConnectedTo() throws {
        let endpoint = try XCTUnwrap(app.endpoint)
        let connected = try XCTUnwrap(app.householdOnTheWeb?.absoluteString)
        XCTAssertTrue(connected.hasSuffix("://rabbit.local/#/preferences/household"), connected)
        app.publicURLs[endpoint.baseURL] = URL(string: "https://media.example.com/")
        XCTAssertEqual(app.householdOnTheWeb?.absoluteString, "https://media.example.com/#/preferences/household")
    }

    func testCastsOnlyToAServerThatNamesAnHttpsPublicAddress() throws {
        let endpoint = try XCTUnwrap(app.endpoint)
        XCTAssertNil(app.castServer, "no public address")
        app.publicURLs[endpoint.baseURL] = URL(string: "http://media.example.com")
        XCTAssertNil(app.castServer, "plain http")
        app.publicURLs[endpoint.baseURL] = URL(string: "https://media.example.com/")
        XCTAssertEqual(app.castServer, "https://media.example.com")
    }
}
