import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// The lobby, its members coming and going, and how it ends.
@MainActor
final class WatchTogetherLobbyTests: XCTestCase {
    var transport: RoutingTransport!
    var model: WatchTogetherModel!
    var output: FakeOutput!
    let clock = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() async throws {
        transport = RoutingTransport()
        output = FakeOutput()
        model = WatchTogetherModel(
            client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
            profileId: 1, itemId: 20, now: { [unowned self] in clock })
    }

    func testAnOpenOneThisDeviceIsNotInOffersJoinNamingItsFirstMember() async {
        transport.routes["GET /watch-together"] = (
            .ok, Fixtures.page([Fixtures.together(status: "joined", more: [(4, "Jason")], playing: true)])
        )
        await model.refresh()
        XCTAssertEqual(transport.queries(.get, "/watch-together"), ["itemId=\(UID.n(20))"])
        XCTAssertNil(model.current)
        XCTAssertEqual(model.joinLabel, "Join Helga", "started or not, with no window")
        XCTAssertNil(model.syncLabel)
    }

    func testOpeningMakesALobbyWithTheOpenerAlone() async {
        transport.routes["POST /watch-together"] = (.created, Fixtures.together(host: (1, "Avery")))
        await model.open()
        XCTAssertEqual(transport.json(.post, "/watch-together")?["itemId"] as? String, "\(UID.n(20))")
        XCTAssertEqual(model.current?.id, 5)
        XCTAssertTrue(model.inLobby)
        XCTAssertTrue(model.inSync)
        XCTAssertEqual(model.lobbyHeading, "Watch Together · 1 here")
        XCTAssertEqual(model.lobbyMembers.map(\.name), ["You"])
        XCTAssertEqual(model.syncLabel, "Watch Together")
        XCTAssertEqual(model.others, [])
        XCTAssertNil(model.stillWatching, "alone, closing asks nothing")
        XCTAssertNil(model.joinLabel)
    }

    func testJoiningALobbyListsEveryMemberAndNamesTheOthers() async {
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([Fixtures.together()]))
        transport.routes["POST /watch-together/\(UID.n(5))/join"] = (
            .ok, Fixtures.together(status: "joined", joined: true, more: [(4, "Jason")])
        )
        await model.refresh()
        await model.join()
        XCTAssertEqual(transport.paths(.post), ["/watch-together/\(UID.n(5))/join"])
        XCTAssertTrue(model.inLobby)
        XCTAssertEqual(model.lobbyHeading, "Watch Together · 3 here")
        XCTAssertEqual(model.lobbyMembers.map(\.name), ["Helga", "You", "Jason"])
        XCTAssertEqual(model.lobbyMembers.map(\.face.id), [UID.n(3), UID.n(1), UID.n(4)])
        XCTAssertEqual(model.others, ["Helga", "Jason"])
        XCTAssertEqual(model.syncLabel, "In sync with Helga and Jason")
        XCTAssertEqual(model.stillWatching, "Helga and Jason are still watching Dune.")
        XCTAssertNil(model.joinLabel)
    }

    func testNamesAreListedWithAnAndBeforeTheLast() {
        XCTAssertEqual(WatchTogetherModel.names(["Helga"]), "Helga")
        XCTAssertEqual(WatchTogetherModel.names(["Helga", "Jason"]), "Helga and Jason")
        XCTAssertEqual(WatchTogetherModel.names(["Helga", "Jason", "Wren"]), "Helga, Jason and Wren")
    }

    func testOneOtherIsStillWatching() async {
        await joined()
        XCTAssertEqual(model.stillWatching, "Helga is still watching Dune.")
        XCTAssertEqual(model.syncLabel, "In sync with Helga")
    }

    func testAMemberAloneSendsAndFollowsTheSharedState() async {
        transport.routes["POST /watch-together"] = (.created, Fixtures.together(host: (1, "Avery")))
        await model.open()
        model.attach(output)
        output.isPaused = true
        output.positionMs = 42_000
        transport.routes["PUT /watch-together/\(UID.n(5))/state"] = (
            .ok, Fixtures.together(host: (1, "Avery"), playing: true, position: 42_000, version: 2)
        )
        await model.play()
        XCTAssertEqual(transport.json(.put, "/watch-together/\(UID.n(5))/state")?["playing"] as? Bool, true)
        XCTAssertFalse(output.isPaused)
        XCTAssertFalse(model.inLobby)
    }

    func testAMemberLeavingIsNamedAndTheRestPlayOn() async {
        transport.routes["POST /watch-together"] = (
            .created, Fixtures.together(status: "joined", joined: true, more: [(4, "Jason"), (6, "Wren")], version: 2)
        )
        await model.open()
        model.attach(output)
        output.isPaused = false
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, more: [(6, "Wren")], playing: true, version: 3)
        )
        await model.poll()
        XCTAssertEqual(model.leftNotice, "Jason left")
        XCTAssertEqual(model.others, ["Helga", "Wren"])
        XCTAssertNil(model.ending)
        XCTAssertFalse(output.isPaused)
    }

    func testEndedByAnotherClosesThePlayerAndSaysWho() async {
        await joined()
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "ended", joined: true, version: 9, endedBy: (3, "Helga"))
        )
        await model.poll()
        XCTAssertNil(model.current)
        XCTAssertEqual(model.ending, .init(notice: "Helga ended Watch Together"))
    }

    func testEndedByThisProfileOrGoneClosesThePlayerSayingNothing() async {
        await joined()
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "ended", joined: true, version: 9, endedBy: (1, "Avery"))
        )
        await model.poll()
        XCTAssertEqual(model.ending, .init(notice: nil))

        await joined()
        XCTAssertNil(model.ending, "a new one is not ending")
        transport.routes["GET /watch-together/\(UID.n(5))"] = (.notFound, Fixtures.error("not_found"))
        await model.poll()
        XCTAssertEqual(model.ending, .init(notice: nil))
    }

    func testLeavingTakesOnlyThisDeviceOutAndEndingIsForAll() async {
        await joined()
        transport.routes["DELETE /watch-together/\(UID.n(5))"] = (.noContent, "")
        await model.leave()
        XCTAssertEqual(transport.queries(.delete, "/watch-together/\(UID.n(5))"), ["scope=self"])
        XCTAssertNil(model.current)
        XCTAssertNil(model.ending, "leaving closes nothing by itself")

        transport.routes["POST /watch-together"] = (
            .created, Fixtures.together(6, status: "joined", joined: true, version: 2)
        )
        await model.open()
        transport.routes["DELETE /watch-together/\(UID.n(6))"] = (.noContent, "")
        await model.endForAll()
        XCTAssertEqual(transport.queries(.delete, "/watch-together/\(UID.n(6))"), ["scope=everyone"])
        XCTAssertNil(model.ending)
    }

    /// Details and the player each run it while they show; the last to close leaves as Leave does, and the
    /// device can join again from the banner.
    func testClosingTheLastScreenShowingItLeaves() async throws {
        await joined()
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        transport.routes["DELETE /watch-together/\(UID.n(5))"] = (.noContent, "")
        let details = Task { await model.run() }
        let player = Task { await model.run() }
        try await Task.sleep(for: .milliseconds(50))
        details.cancel()
        await details.value
        try await Task.sleep(for: WatchTogetherModel.leaveGrace + .milliseconds(200))
        XCTAssertEqual(transport.queries(.delete, "/watch-together/\(UID.n(5))"), [], "the player still shows it")
        XCTAssertNotNil(model.current)
        player.cancel()
        await player.value
        try await until { !self.transport.queries(.delete, "/watch-together/\(UID.n(5))").isEmpty }
        XCTAssertEqual(transport.queries(.delete, "/watch-together/\(UID.n(5))"), ["scope=self"])
        XCTAssertNil(model.current)
        XCTAssertNil(model.ending, "leaving closes nothing by itself")
    }

    func testAPlayerRebuiltInPlaceStaysIn() async throws {
        await joined()
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        let player = Task { await model.run() }
        try await Task.sleep(for: .milliseconds(50))
        player.cancel()
        await player.value
        let rebuilt = Task { await model.run() }
        try await Task.sleep(for: WatchTogetherModel.leaveGrace + .milliseconds(200))
        XCTAssertEqual(transport.queries(.delete, "/watch-together/\(UID.n(5))"), [])
        XCTAssertNotNil(model.current)
        rebuilt.cancel()
        await rebuilt.value
    }

    func testPlayIsPlayTogetherOnlyOnceJoined() async {
        let none: WatchTogetherModel? = nil
        XCTAssertNil(none.synced)
        XCTAssertEqual(none.playLabel("Resume"), "Resume")
        let outside: WatchTogetherModel? = model
        XCTAssertEqual(outside.playLabel("Play"), "Play")
        await joined()
        XCTAssertTrue(outside.synced === model)
        XCTAssertEqual(outside.playLabel("Resume"), "Play Together")
    }

    /// Each close waits its own grace: one that ran out while a later screen was between closing and
    /// opening again would leave.
    func testAPlayerRebuiltTwiceStaysIn() async throws {
        await joined()
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        let first = Task { await model.run() }
        try await Task.sleep(for: .milliseconds(50))
        first.cancel()
        await first.value
        let second = Task { await model.run() }
        try await Task.sleep(for: .milliseconds(350))
        second.cancel()
        await second.value
        try await Task.sleep(for: .milliseconds(200))
        let third = Task { await model.run() }
        try await Task.sleep(for: WatchTogetherModel.leaveGrace + .milliseconds(200))
        XCTAssertEqual(transport.queries(.delete, "/watch-together/\(UID.n(5))"), [])
        XCTAssertNotNil(model.current)
        third.cancel()
        await third.value
    }

    func testClosingDetailsOutsideOneLeavesNothing() async throws {
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([]))
        let details = Task { await model.run() }
        try await Task.sleep(for: .milliseconds(50))
        details.cancel()
        await details.value
        try await Task.sleep(for: WatchTogetherModel.leaveGrace + .milliseconds(200))
        XCTAssertEqual(transport.paths(.delete), [])
    }

    private func joined() async {
        transport.routes["POST /watch-together"] = (
            .created, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        await model.open()
    }
}
