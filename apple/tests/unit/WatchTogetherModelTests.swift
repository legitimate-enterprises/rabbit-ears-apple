import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension Fixtures {
    static func member(
        _ id: UID, _ name: String, role: String, thisDevice: Bool? = nil, color: String? = nil,
        avatarUrl: String? = nil
    ) -> String {
        let here =
            thisDevice.map { #","thisDevice":\#($0)"# } ?? ""
            + (color.map { #","color":"\#($0)""# } ?? "") + (avatarUrl.map { #","avatarUrl":"\#($0)""# } ?? "")
        return #"{"accountId":"\#(id)","name":"\#(name)","role":"\#(role)","deviceName":"Living room","#
            + #""platform":"tvos","present":true,"joinedAt":"2026-11-14T20:00:00Z"\#(here)}"#
    }

    /// Helga (3) opened it on Dune; Avery (1), the signed-in adult, is in it once joined, then each of `more`. The
    /// server's clock matches the tests' and the state is in effect from now. It has started once it plays.
    static func together(
        _ id: UID = 5, status: String = "waiting", host: (UID, String) = (3, "Helga"), joined: Bool = false,
        more: [(UID, String)] = [], started: Bool? = nil, playing: Bool = false, position: Int64 = 0,
        version: Int = 1, pausedBy: (UID, String)? = nil, endedBy: (UID, String)? = nil,
        effectiveAt: Int64 = 1_000_000_000, serverTime: Int64 = 1_000_000_000, hold: String? = nil
    ) -> String {
        var members = [member(host.0, host.1, role: "host")]
        if joined { members.append(member(host.0 == 1 ? 3 : 1, host.0 == 1 ? "Helga" : "Avery", role: "guest")) }
        members += more.map { member($0.0, $0.1, role: "guest") }
        let paused = pausedBy.map { #","pausedById":"\#($0.0)","pausedByName":"\#($0.1)""# } ?? ""
        let ended = endedBy.map { #","endedById":"\#($0.0)","endedByName":"\#($0.1)""# } ?? ""
        let held = hold.map { #","hold":\#($0)"# } ?? ""
        return #"{"id":"\#(id)","itemId":"\#(UID.n(20))","kind":"movie","title":"Dune","status":"\#(status)","#
            + #""started":\#(started ?? playing),"members":[\#(members.joined(separator: ","))],"#
            + #""joinBy":"2026-11-14T20:05:00Z","joinMsLeft":0,"playing":\#(playing),"#
            + #""positionMs":\#(position),"version":\#(version),"serverTime":"2026-11-14T20:00:48Z","#
            + #""openedAt":"2026-11-14T20:00:00Z","serverTimeMs":\#(serverTime),"effectiveAtMs":\#(effectiveAt),"#
            + #""effectivePositionMs":\#(position)\#(paused)\#(ended)\#(held)}"#
    }
}

@MainActor
final class WatchTogetherModelTests: XCTestCase {
    var transport: RoutingTransport!
    var model: WatchTogetherModel!
    var output: FakeOutput!
    var clock = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() async throws {
        transport = RoutingTransport()
        output = FakeOutput()
        model = WatchTogetherModel(
            client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
            profileId: 1, itemId: 20, now: { [unowned self] in clock })
    }

    func testMyOwnOpenOneIsCurrentAfterARefresh() async {
        transport.routes["GET /watch-together"] = (
            .ok, Fixtures.page([Fixtures.together(9, host: (1, "Avery")), Fixtures.together(5)])
        )
        await model.refresh()
        XCTAssertEqual(model.current?.id, 9)
        XCTAssertNil(model.joinLabel)
    }

    func testAMemberOutsideThePlayerStartsItWhenPlayingTurnsTrue() async {
        var started: [Int64] = []
        model.onStart = { started.append($0) }
        transport.routes["POST /watch-together"] = (.created, Fixtures.together(host: (1, "Avery")))
        await model.open()
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", host: (1, "Avery"), joined: true, version: 2)
        )
        await model.poll()
        XCTAssertEqual(started, [])
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok,
            Fixtures.together(
                status: "joined", host: (1, "Avery"), joined: true, playing: true, position: 90_000, version: 3)
        )
        await model.poll()
        await model.poll()
        XCTAssertEqual(started, [90_000])
    }

    func testPollsApplyPlayingAndSeekOnlyWhenMoreThanHalfASecondOff() async {
        await joined()
        model.attach(output)
        output.isPaused = true
        output.positionMs = 60_300
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, playing: true, position: 60_000, version: 3)
        )
        await model.poll()
        XCTAssertFalse(output.isPaused)
        XCTAssertEqual(output.seeks, [])

        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, playing: true, position: 65_000, version: 3)
        )
        output.positionMs = 61_500
        await model.poll()
        XCTAssertEqual(output.seeks, [65_000])
        XCTAssertEqual(model.sharedPositionMs(at: clock.addingTimeInterval(2)), 67_000, "it runs on while playing")

        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok,
            Fixtures.together(
                status: "joined", joined: true, position: 70_000, version: 4, pausedBy: (3, "Helga"))
        )
        output.positionMs = 69_800
        await model.poll()
        XCTAssertTrue(output.isPaused)
        XCTAssertEqual(output.seeks, [65_000])
        XCTAssertEqual(model.pausedNotice, "Helga paused")
    }

    /// Polls the shared position 65 s while the player sits `off` ms behind it.
    private func seeks(whenOff off: Int64, transcoding: Bool, external: Bool = false) async -> [Int64] {
        await joined()
        output.isExternal = external
        model.attach(output, transcoding: { transcoding })
        output.positionMs = 65_000 - off
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, playing: true, position: 65_000, version: 3)
        )
        await model.poll()
        return output.seeks
    }

    func testATranscodeToleratesTwoSecondsOff() async {
        let tolerated = await seeks(whenOff: 2_000, transcoding: true)
        XCTAssertEqual(tolerated, [])
    }

    func testATranscodeSeeksFourSecondsOff() async {
        let corrected = await seeks(whenOff: 4_000, transcoding: true)
        XCTAssertEqual(corrected, [65_000])
    }

    func testATranscodeToleratesBeingAheadToo() async {
        let tolerated = await seeks(whenOff: -2_000, transcoding: true)
        XCTAssertEqual(tolerated, [])
    }

    func testADirectPlayStillSeeksOneSecondOff() async {
        let corrected = await seeks(whenOff: 1_000, transcoding: false)
        XCTAssertEqual(corrected, [65_000])
    }

    func testAnAirPlayedDirectPlayToleratesOneAndAHalfSecondsOff() async {
        let tolerated = await seeks(whenOff: 1_500, transcoding: false, external: true)
        XCTAssertEqual(tolerated, [])
    }

    func testAnAirPlayedDirectPlaySeeksThreeSecondsOff() async {
        let corrected = await seeks(whenOff: 3_000, transcoding: false, external: true)
        XCTAssertEqual(corrected, [65_000])
    }

    func testAnAirPlayedTranscodeKeepsTheTranscodesLooserThreshold() async {
        let tolerated = await seeks(whenOff: 2_500, transcoding: true, external: true)
        XCTAssertEqual(tolerated, [])
    }

    func testABufferingPlayerIsNotSeekedAgainUntilItPlays() async {
        await joined()
        model.attach(output)
        output.isBuffering = true
        output.positionMs = 10_000
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, playing: true, position: 65_000, version: 3)
        )
        await model.poll()
        XCTAssertEqual(output.seeks, [])
        output.isBuffering = false
        await model.poll()
        XCTAssertEqual(output.seeks, [65_000])
    }

    func testAnAnswerOlderThanOneAlreadyAppliedIsIgnored() async {
        await joined()
        model.attach(output)
        output.isPaused = false
        transport.routes["PUT /watch-together/\(UID.n(5))/state"] = (
            .ok, Fixtures.together(status: "joined", joined: true, position: 10_000, version: 6, pausedBy: (1, "Avery"))
        )
        await model.pause()
        XCTAssertTrue(output.isPaused)
        XCTAssertNil(model.pausedNotice, "no notice for one’s own pause")
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, playing: true, version: 5)
        )
        await model.poll()
        XCTAssertTrue(output.isPaused)
        XCTAssertEqual(model.current?.version, 6)
    }

    func testViewerActionsSendTheStateWithThePlayersPosition() async {
        await joined()
        model.attach(output)
        output.isPaused = true
        output.positionMs = 42_000
        transport.routes["PUT /watch-together/\(UID.n(5))/state"] = (
            .ok, Fixtures.together(status: "joined", joined: true, playing: true, position: 42_000, version: 4)
        )
        await model.play()
        XCTAssertFalse(output.isPaused)
        XCTAssertEqual(transport.json(.put, "/watch-together/\(UID.n(5))/state")?["playing"] as? Bool, true)
        XCTAssertEqual(transport.json(.put, "/watch-together/\(UID.n(5))/state")?["positionMs"] as? Int, 42_000)

        transport.routes["PUT /watch-together/\(UID.n(5))/state"] = (
            .ok, Fixtures.together(status: "joined", joined: true, playing: true, position: 600_000, version: 5)
        )
        await model.seek(toMs: 600_000)
        XCTAssertEqual(output.seeks, [600_000])
        XCTAssertEqual(transport.json(.put, "/watch-together/\(UID.n(5))/state")?["positionMs"] as? Int, 600_000)
        XCTAssertEqual(transport.json(.put, "/watch-together/\(UID.n(5))/state")?["playing"] as? Bool, true)
    }

    func testOneLeftIsNotTakenBackByALaterRefresh() async {
        await joined()
        transport.routes["DELETE /watch-together/\(UID.n(5))"] = (.internalServerError, Fixtures.error("internal"))
        await model.leave()
        transport.routes["GET /watch-together"] = (
            .ok, Fixtures.page([Fixtures.together(status: "joined", joined: true, version: 2)])
        )
        await model.refresh()
        XCTAssertNil(model.current)
        XCTAssertNil(model.joinLabel)
    }

    func testAPollAnsweredAfterLeavingDoesNotReopenThePlayer() async {
        await joined()
        var started: [Int64] = []
        model.onStart = { started.append($0) }
        transport.routes["DELETE /watch-together/\(UID.n(5))"] = (.noContent, "")
        let arrived = expectation(description: "the poll is in flight")
        let release = DispatchSemaphore(value: 0)
        transport.respond = { sent in
            guard sent.method == .get else { return nil }
            arrived.fulfill()
            release.wait()
            return (
                .ok, Fixtures.together(status: "joined", joined: true, playing: true, position: 90_000, version: 7)
            )
        }
        let model = model!
        let poll = Task { await model.poll() }
        await fulfillment(of: [arrived], timeout: 5)
        await model.leave()
        release.signal()
        await poll.value
        XCTAssertNil(model.current)
        XCTAssertEqual(started, [])
    }

    func testAForbiddenOpenShowsTheMessage() async {
        transport.routes["POST /watch-together"] = (
            .forbidden, Fixtures.error("forbidden", "Kids can’t watch together.")
        )
        await model.open()
        XCTAssertNil(model.current)
        XCTAssertEqual(model.error, "Kids can’t watch together.")
    }

    func testAPlayAheadStartsThePlayerAtItsInstant() async {
        await joined()
        model.attach(output)
        output.isPaused = true
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok,
            Fixtures.together(
                status: "joined", joined: true, playing: true, position: 30_000, version: 3,
                effectiveAt: 1_000_001_500)
        )
        await model.poll()
        XCTAssertTrue(output.isPaused, "nothing before the instant")
        XCTAssertEqual(output.scheduled.map(\.ms), [30_000])
        XCTAssertEqual(output.scheduled.first?.after ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(model.sharedPositionMs(at: clock), 30_000, "held until it starts")
    }

    func testAPauseAheadAppliesAtItsInstant() async {
        await joined()
        model.attach(output)
        output.isPaused = false
        output.positionMs = 5_000
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok,
            Fixtures.together(
                status: "joined", joined: true, position: 5_000, version: 3, effectiveAt: 1_000_000_100)
        )
        await model.poll()
        XCTAssertFalse(output.isPaused)
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(output.isPaused)
        XCTAssertEqual(output.seeks, [])
    }

    func testTheClockComesFromTheQuickestQuickPollAndHeldPollsWaitForTheNextVersion() async {
        await joined()
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, version: 2, serverTime: 1_000_060_000)
        )
        await model.poll()
        XCTAssertEqual(model.offsetMs, 60_000)
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, version: 2, serverTime: 1_000_090_000)
        )
        await model.poll(held: true)
        XCTAssertEqual(model.offsetMs, 60_000, "a held answer says nothing of the clock")
        XCTAssertEqual(
            transport.queries(.get, "/watch-together/\(UID.n(5))"), ["waits=true", "after=2&rttMs=0&waits=true"])
    }

    func testPlayTogetherOnDetailsPlaysForAllAndOpensThePlayer() async {
        await joined()
        var started: [Int64] = []
        model.onStart = { started.append($0) }
        transport.routes["PUT /watch-together/\(UID.n(5))/state"] = (
            .ok,
            Fixtures.together(
                status: "joined", joined: true, playing: true, position: 0, version: 3, effectiveAt: 1_000_001_000)
        )
        await model.playTogether()
        XCTAssertEqual(transport.json(.put, "/watch-together/\(UID.n(5))/state")?["playing"] as? Bool, true)
        XCTAssertEqual(transport.json(.put, "/watch-together/\(UID.n(5))/state")?["positionMs"] as? Int, 0)
        XCTAssertEqual(started, [0])
    }

    private func joined() async {
        transport.routes["POST /watch-together"] = (
            .created, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        await model.open()
    }
}

/// Who gets a Watch together: the active profile, whichever kind it is.
@MainActor
final class WatchTogetherProfileTests: XCTestCase {
    func testAKidWatchesTogetherAsAnAdultDoes() async throws {
        let waiting = Fixtures.together()
        let joined = Fixtures.together(status: "joined", more: [(2, "Robin")])
        let transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "POST /profiles/\(UID.n(2))/unlock": (.noContent, ""),
            "GET /watch-together": (.ok, Fixtures.page([waiting])),
            "POST /watch-together/\(UID.n(5))/join": (.ok, joined),
        ])
        let app = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport,
            replicaDirectory: Fixtures.replicas)
        try await app.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        XCTAssertNil(app.watchTogether(itemId: 20), "nobody is watching yet")
        try await app.choose(XCTUnwrap(app.profiles.last), pin: "1234")
        XCTAssertEqual(app.activeProfile?.kind, .kid)

        let together = try XCTUnwrap(app.watchTogether(itemId: 20))
        await together.refresh()
        XCTAssertEqual(together.invite?.id, 5)
        await together.join()
        XCTAssertTrue(together.inSync)
        XCTAssertEqual(together.others, ["Helga"])
    }
}
