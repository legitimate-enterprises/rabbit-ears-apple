import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class DeepLinkTests: XCTestCase {
    let id = UID.n(7)
    let profile = UID.n(1)

    func testParsesEachRouteWithAndWithoutAProfile() throws {
        let item = DeepLink(route: .item, itemId: id)
        let play = DeepLink(route: .play, itemId: id)
        let cases: [(String, DeepLink)] = [
            ("rabbit-ears://item/\(id)", item),
            ("rabbit-ears://play/\(id)", play),
            ("rabbit-ears://item/\(id)?profile=\(profile)", DeepLink(route: .item, itemId: id, profileId: profile)),
            ("rabbit-ears://play/\(id)?profile=\(profile)", DeepLink(route: .play, itemId: id, profileId: profile)),
            ("rabbit-ears://play/\(id)/", play),
            ("RABBIT-EARS://play/\(id)", play),
            ("rabbit-ears://item/\(id.description.uppercased())", item),
            (
                "rabbit-ears://item/\(id)?profile=\(profile)&from=shelf",
                DeepLink(route: .item, itemId: id, profileId: profile)
            ),
        ]
        for (text, link) in cases { XCTAssertEqual(URL(string: text).flatMap(DeepLink.init), link, text) }
    }

    func testIgnoresWhatIsNotOneOfOurLinks() {
        let bad = [
            "https://item/\(id)",
            "rabbit-ears://show/\(id)",
            "rabbit-ears://item",
            "rabbit-ears://item/",
            "rabbit-ears://item/not-an-id",
            "rabbit-ears://item/\(UUID().uuidString.lowercased())",
            "rabbit-ears://item/\(id)/extra",
            "rabbit-ears:item/\(id)",
            "rabbit-ears:///item/\(id)",
            "rabbit-ears://item/\(id)?profile=",
            "rabbit-ears://item/\(id)?profile=nobody",
            "rabbit-ears://item/\(id)?profile=\(profile)&profile=\(UID.n(2))",
        ]
        for text in bad { XCTAssertNil(URL(string: text).flatMap(DeepLink.init), text) }
    }

    func testURLRoundTrips() {
        let link = DeepLink(route: .play, itemId: id, profileId: profile)
        XCTAssertEqual(link.url.absoluteString, "rabbit-ears://play/\(id)?profile=\(profile)")
        XCTAssertEqual(DeepLink(link.url), link)
        XCTAssertEqual(DeepLink(route: .item, itemId: id).url.absoluteString, "rabbit-ears://item/\(id)")
    }

    func testTheItemDecidesWhetherPlayPlays() {
        for (kind, plays) in [("movie", true), ("episode", true), ("show", false), ("season", false)] {
            let item = Fixtures.decode(Fixtures.item(id, kind, "T"), as: Item.self)
            XCTAssertEqual(DeepLink(route: .item, itemId: id).target(item), .details(item), kind)
            XCTAssertEqual(
                DeepLink(route: .play, itemId: id).target(item), plays ? .play(item) : .details(item), kind)
        }
    }

    func testAnItemTheProfileCannotSeeIsUnavailable() {
        XCTAssertEqual(DeepLink(route: .play, itemId: id).target(nil), .unavailable)
        let other = Fixtures.decode(Fixtures.item(UID.n(8), "movie", "T"), as: Item.self)
        XCTAssertEqual(DeepLink(route: .play, itemId: id).target(other), .unavailable)
    }

    func testPicksTheLinkedProfileOnlyWithoutAPin() {
        let profiles = [Fixtures.adult, Fixtures.kid].map { Fixtures.decode($0, as: Account.self) }
        XCTAssertEqual(DeepLink(route: .item, itemId: id, profileId: 1).profile(in: profiles)?.id, UID.n(1))
        XCTAssertNil(DeepLink(route: .item, itemId: id, profileId: 2).profile(in: profiles), "has a PIN")
        XCTAssertNil(DeepLink(route: .item, itemId: id, profileId: 3).profile(in: profiles), "not here")
        XCTAssertNil(DeepLink(route: .item, itemId: id).profile(in: profiles), "names none")
    }
}

@MainActor
final class DeepLinkModelTests: XCTestCase {
    var store: MemoryCredentialStore!
    var transport: RoutingTransport!
    var model: AppModel!

    override func setUp() async throws {
        store = MemoryCredentialStore()
        transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
            "POST /me/lock": (.noContent, ""),
            "POST /profiles/\(UID.n(1))/unlock": (.noContent, ""),
            "POST /profiles/\(UID.n(2))/unlock": (.noContent, ""),
        ])
        model = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, replicaDirectory: Fixtures.replicas)
    }

    private func link(_ profile: UID?) -> URL { DeepLink(route: .play, itemId: 7, profileId: profile).url }

    private func signIn() async throws {
        try await model.signIn(server: "rabbit.local", email: "a@example.test", password: "secret")
    }

    func testMalformedLinksAreIgnored() async {
        await model.open(URL(string: "rabbit-ears://nope/7")!)
        XCTAssertNil(model.pendingLink)
    }

    func testALinkSignedOutIsHeldAndALaterOneReplacesIt() async {
        await model.open(link(nil))
        await model.open(link(2))
        XCTAssertEqual(model.pendingLink?.profileId, UID.n(2))
        XCTAssertEqual(model.phase, .starting)
    }

    func testALinkedProfileWithoutAPinIsPickedWithoutWhosWatching() async throws {
        await model.open(link(1))
        try await signIn()
        XCTAssertEqual(model.phase, .browsing)
        XCTAssertEqual(model.activeProfile?.id, UID.n(1))
        XCTAssertNotNil(model.pendingLink, "acted on once browsing")
    }

    func testALinkedProfileWithAPinOrNotHereLeavesWhosWatching() async throws {
        for profile in [UID.n(2), UID.n(3)] {
            setUpModel()
            await model.open(link(profile))
            try await signIn()
            XCTAssertEqual(model.phase, .choosingProfile, "\(profile)")
            XCTAssertNil(model.activeProfile)
            XCTAssertNotNil(model.pendingLink)
        }
    }

    func testALinkArrivingAtWhosWatchingPicksItsProfile() async throws {
        try await signIn()
        XCTAssertEqual(model.phase, .choosingProfile)
        await model.open(link(1))
        XCTAssertEqual(model.phase, .browsing)
        XCTAssertEqual(model.activeProfile?.id, UID.n(1))
    }

    func testALinkForAnotherProfileNeverSwitches() async throws {
        try await signIn()
        try await model.choose(Fixtures.decode(Fixtures.kid, as: Account.self), pin: "1234")
        await model.open(link(1))
        XCTAssertEqual(model.activeProfile?.id, UID.n(2))
        XCTAssertEqual(model.pendingLink?.profileId, UID.n(1))
    }

    private func setUpModel() {
        model = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport,
            replicaDirectory: Fixtures.replicas)
    }
}
