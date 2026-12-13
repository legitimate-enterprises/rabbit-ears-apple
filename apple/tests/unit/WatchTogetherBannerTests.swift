import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class WatchTogetherBannerTests: XCTestCase {
    var transport: RoutingTransport!
    var client: Client!
    var banner: WatchTogetherBanner!

    override func setUp() async throws {
        transport = RoutingTransport()
        client = ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport)
        banner = WatchTogetherBanner()
    }

    /// Helga's on Dune with `more` joined, and this device in it when `here`.
    private func together(_ id: UID, _ more: [(UID, String)] = [], here: Bool = false) -> String {
        var json = Fixtures.together(id, more: more)
        if here {
            json = json.replacingOccurrences(
                of: Fixtures.member(3, "Helga", role: "host"),
                with: Fixtures.member(3, "Helga", role: "host") + ","
                    + Fixtures.member(1, "Avery", role: "guest", thisDevice: true))
        }
        return json
    }

    func testItNamesWhoStartedItAndWhoJoined() async {
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([together(5)]))
        await banner.refresh(client)
        XCTAssertEqual(transport.queries(.get, "/watch-together"), [""])
        XCTAssertEqual(banner.text, "Helga started a Watch Together for Dune.")
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([together(5, [(4, "Jason")])]))
        await banner.refresh(client)
        XCTAssertEqual(banner.text, "Helga started a Watch Together for Dune. Jason joined.")
        transport.routes["GET /watch-together"] = (
            .ok, Fixtures.page([together(5, [(4, "Jason"), (6, "Carl"), (7, "Dot")])])
        )
        await banner.refresh(client)
        XCTAssertEqual(banner.text, "Helga started a Watch Together for Dune. Jason, Carl and Dot joined.")
    }

    func testItNamesTheOpenerOnlyWhileTheyAreInIt() async {
        let gone = Fixtures.together(5, host: (4, "Jason"), more: [(3, "Helga")], createdBy: 9)
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([gone]))
        await banner.refresh(client)
        XCTAssertEqual(banner.text, "Jason and Helga are in a Watch Together for Dune.")
        let alone = Fixtures.together(5, host: (4, "Jason"), createdBy: .some(nil))
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([alone]))
        await banner.refresh(client)
        XCTAssertEqual(banner.text, "Jason is in a Watch Together for Dune.")
        let second = Fixtures.together(5, host: (4, "Jason"), more: [(3, "Helga")], createdBy: 3)
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([second]))
        await banner.refresh(client)
        XCTAssertEqual(banner.text, "Helga started a Watch Together for Dune. Jason joined.")
    }

    func testAPersonOnSeveralDevicesIsNamedOnce() async {
        // Helga opened it on two devices and Jason joined on two.
        let json = Fixtures.together(5, more: [(4, "Jason")]).replacingOccurrences(
            of: Fixtures.member(3, "Helga", role: "host"),
            with: Fixtures.member(3, "Helga", role: "host") + "," + Fixtures.member(3, "Helga", role: "guest")
        ).replacingOccurrences(
            of: Fixtures.member(4, "Jason", role: "guest"),
            with: Fixtures.member(4, "Jason", role: "guest") + "," + Fixtures.member(4, "Jason", role: "guest"))
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([json]))
        await banner.refresh(client)
        XCTAssertEqual(banner.text, "Helga started a Watch Together for Dune. Jason joined.")
    }

    func testTheNewestThisDeviceIsNotInAndHasNotDismissedIsShown() async {
        transport.routes["GET /watch-together"] = (
            .ok, Fixtures.page([together(9, here: true), together(8), together(7)])
        )
        await banner.refresh(client)
        XCTAssertEqual(banner.shown?.id, 8)
        banner.dismiss()
        XCTAssertEqual(banner.shown?.id, 7)
        await banner.refresh(client)
        XCTAssertEqual(banner.shown?.id, 7, "dismissed stays hidden")
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([together(8)]))
        await banner.refresh(client)
        XCTAssertNil(banner.shown, "gone once it ends")
    }

    func testJoiningHidesItAndSaysWhichTitle() async {
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([together(5)]))
        transport.routes["POST /watch-together/\(UID.n(5))/join"] = (.ok, together(5, here: true))
        await banner.refresh(client)
        let joined = await banner.join(client)
        XCTAssertEqual(transport.paths(.post), ["/watch-together/\(UID.n(5))/join"])
        XCTAssertEqual(joined?.itemId, 20)
        XCTAssertEqual(joined?.kind, .movie)
        XCTAssertNil(banner.shown)
    }

    func testAFailedJoinKeepsItAndSaysWhy() async {
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([together(5)]))
        transport.routes["POST /watch-together/\(UID.n(5))/join"] = (.conflict, Fixtures.error("conflict", "It ended."))
        await banner.refresh(client)
        let joined = await banner.join(client)
        XCTAssertNil(joined)
        XCTAssertEqual(banner.shown?.id, 5)
        XCTAssertEqual(banner.error, "It ended.")
    }

    func testItAsksAgainOnEveryWatchTogetherEventAndResync() async throws {
        let live = LiveFeed()
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([]))
        let following = Task { [banner, client] in await banner!.follow(live, client: client!) }
        for _ in 0..<300 where transport.queries(.get, "/watch-together").isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([together(5)]))
        live.tell([Fixtures.decode(#"{"kind":"playlist"}"#, as: LiveEvent.self)])
        live.tell([Fixtures.decode(#"{"kind":"watch_together","change":"opened"}"#, as: LiveEvent.self)])
        live.tell([])
        for _ in 0..<300 where transport.queries(.get, "/watch-together").count < 3 {
            try await Task.sleep(for: .milliseconds(10))
        }
        following.cancel()
        await following.value
        XCTAssertEqual(transport.queries(.get, "/watch-together").count, 3, "not for a playlist")
        XCTAssertEqual(banner.shown?.id, 5)
    }
}
