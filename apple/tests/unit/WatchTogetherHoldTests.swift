import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension Fixtures {
    /// Hold 8 on `position`, with a row per device.
    static func hold(_ id: UID = 8, position: Int64, _ devices: [String]) -> String {
        #"{"id":"\#(id)","positionMs":\#(position),"devices":[\#(devices.joined(separator: ","))]}"#
    }

    static func holdDevice(_ id: UID, _ name: String, _ status: String, device: String? = nil) -> String {
        let named = device.map { #","deviceName":"\#($0)""# } ?? ""
        return #"{"accountId":"\#(id)","name":"\#(name)","status":"\#(status)","thisDevice":\#(id == 1)\#(named)}"#
    }
}

/// Waiting for everyone: a play holds every player paused on one frame until each device is ready.
@MainActor
final class WatchTogetherHoldTests: XCTestCase {
    var transport: RoutingTransport!
    var model: WatchTogetherModel!
    var output: FakeOutput!
    var clock = Date(timeIntervalSince1970: 1_000_000)
    let path = "/watch-together/\(UID.n(5))"

    override func setUp() async throws {
        transport = RoutingTransport()
        output = FakeOutput()
        model = WatchTogetherModel(
            client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
            profileId: 1, itemId: 20, now: { [unowned self] in clock })
        transport.routes["POST /watch-together"] = (
            .created, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        await model.open()
    }

    /// Helga is buffering and Avery, this device, is opening, held on 65 s.
    func held(version: Int = 3, hold: UID = 8, position: Int64 = 65_000, helga: String = "buffering") -> String {
        Fixtures.together(
            status: "joined", joined: true, started: true, position: position, version: version,
            hold: Fixtures.hold(
                hold, position: position,
                [Fixtures.holdDevice(3, "Helga", helga), Fixtures.holdDevice(1, "Avery", "opening")]))
    }

    private func hear(_ state: String) async {
        transport.routes["GET \(path)"] = (.ok, state)
        await model.poll()
    }

    private var reports: [[String: Any]] {
        transport.sent.filter { $0.path == "\(path)/readiness" }.compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any]
        }
    }

    func testEveryPollActionAndJoinSaysThisDeviceWaits() async {
        await hear(Fixtures.together(status: "joined", joined: true, version: 3))
        transport.routes["PUT \(path)/state"] = (.ok, Fixtures.together(status: "joined", joined: true, version: 4))
        await model.play()
        XCTAssertEqual(transport.queries(.get, path), ["waits=true"])
        XCTAssertEqual(transport.queries(.put, "\(path)/state"), ["rttMs=0&waits=true"])

        let other = WatchTogetherModel(
            client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
            profileId: 1, itemId: 20)
        transport.routes["GET /watch-together"] = (.ok, Fixtures.page([Fixtures.together(9)]))
        transport.routes["POST /watch-together/\(UID.n(9))/join"] = (.ok, Fixtures.together(9, joined: true))
        await other.refresh()
        await other.join()
        XCTAssertEqual(transport.queries(.post, "/watch-together/\(UID.n(9))/join"), ["waits=true"])
    }

    func testAHoldOpensThePlayerOnceAtItsPosition() async {
        var started: [Int64] = []
        model.onStart = { started.append($0) }
        await hear(held())
        await hear(held(version: 4, helga: "ready"))
        XCTAssertEqual(started, [65_000])
    }

    func testAHeldPlayerPausesOnTheExactFrameEvenOnATranscode() async {
        model.attach(output, transcoding: { true })
        output.positionMs = 65_200
        await hear(held())
        XCTAssertTrue(output.isPaused)
        XCTAssertEqual(output.seeks, [65_000])
        XCTAssertTrue(model.held)
    }

    func testReadinessFollowsThePlayerAndIsReportedOncePerChange() async throws {
        transport.routes["PUT \(path)/readiness"] = (.ok, held(version: 4))
        await hear(held())
        await model.checkHold()
        await model.checkHold()
        model.playerOpened()
        await model.checkHold()
        output.readiness = .starting
        model.attach(output)
        await model.checkHold()
        output.readiness = .buffering
        await model.checkHold()
        output.readiness = .ready
        await model.checkHold()
        output.positionMs = 64_000
        await model.checkHold()
        XCTAssertEqual(
            reports.map { $0["status"] as? String }, ["opening", "starting", "buffering", "ready", "buffering"])
        XCTAssertEqual(reports.first?["holdId"] as? String, "\(UID.n(8))")
    }

    func testANewHoldIsReportedAgain() async {
        transport.routes["PUT \(path)/readiness"] = (.ok, held(version: 4))
        model.attach(output)
        await hear(held())
        await model.checkHold()
        transport.routes["PUT \(path)/readiness"] = (.ok, held(version: 6, hold: 9, position: 120_000))
        await hear(held(version: 5, hold: 9, position: 120_000))
        await model.checkHold()
        XCTAssertEqual(reports.map { $0["status"] as? String }, ["ready", "ready"])
        XCTAssertEqual(reports.last?["holdId"] as? String, "\(UID.n(9))")
    }

    func testTheLastReadyStartsThisPlayerAtTheInstant() async {
        model.attach(output)
        await hear(held())
        transport.routes["PUT \(path)/readiness"] = (
            .ok,
            Fixtures.together(
                status: "joined", joined: true, playing: true, position: 65_000, version: 4,
                effectiveAt: 1_000_000_300)
        )
        await model.checkHold()
        XCTAssertFalse(model.held)
        XCTAssertEqual(output.scheduled.map(\.ms), [65_000])
    }

    func testASeekDuringAHoldPlaysFromThereRatherThanCancelling() async {
        model.attach(output)
        await hear(held())
        transport.routes["PUT \(path)/state"] = (.ok, held(version: 4, hold: 9, position: 120_000))
        await model.seek(toMs: 120_000)
        XCTAssertEqual(transport.json(.put, "\(path)/state")?["playing"] as? Bool, true)
    }

    func testTheListShowsOnlyOnceAHoldHasLastedASecond() async {
        await hear(held())
        await model.checkHold()
        XCTAssertNil(model.waiting)
        clock += 1.1
        await model.checkHold()
        XCTAssertEqual(model.waiting?.map(\.name), ["Helga", "Avery"])
        await hear(held(version: 4, helga: "ready"))
        XCTAssertEqual(model.waiting?.first?.status, .ready)
    }

    func testAHoldUnderASecondNeverShows() async {
        await hear(held())
        await hear(Fixtures.together(status: "joined", joined: true, playing: true, position: 65_000, version: 4))
        clock += 2
        await model.checkHold()
        XCTAssertNil(model.waiting)
    }

    func testEveryoneReadyTicksEveryRowForAMomentThenClears() async {
        await hear(held())
        clock += 1.1
        await model.checkHold()
        await hear(Fixtures.together(status: "joined", joined: true, playing: true, position: 65_000, version: 4))
        XCTAssertEqual(model.waiting?.map(\.status), [.ready, .ready])
        clock += 0.3
        await model.checkHold()
        XCTAssertNotNil(model.waiting)
        clock += 0.3
        await model.checkHold()
        XCTAssertNil(model.waiting)
    }

    func testACancelledHoldClearsTheListAtOnce() async {
        await hear(held())
        clock += 1.1
        await model.checkHold()
        await hear(
            Fixtures.together(status: "joined", joined: true, position: 65_000, version: 4, pausedBy: (3, "Helga")))
        XCTAssertNil(model.waiting)
        XCTAssertEqual(model.pausedNotice, "Helga paused")
    }

    func testNoPausedNoticeShowsDuringAHold() async {
        await hear(
            Fixtures.together(
                status: "joined", joined: true, position: 65_000, version: 3, pausedBy: (3, "Helga"),
                hold: Fixtures.hold(position: 65_000, [Fixtures.holdDevice(3, "Helga", "ready")])))
        XCTAssertNil(model.pausedNotice)
    }

    func testARowNamesTheDeviceOnlyWhenTheServerDoes() {
        let rows = Fixtures.decode(
            "[\(Fixtures.holdDevice(3, "Helga", "not_responding")),"
                + "\(Fixtures.holdDevice(1, "Avery", "starting", device: "iPad"))]",
            as: [WatchTogetherHoldDevice].self)
        XCTAssertEqual(rows.map(WatchTogetherModel.waitName), ["Helga", "Avery · iPad"])
        XCTAssertEqual(
            rows.map { WatchTogetherModel.waitDetails($0.status) }, ["(not responding)", "(starting the stream)"])
    }

    func testACorrectingSeekIsReportedAsASyncJump() async {
        var jumps: [Int64] = []
        model.attach(output, jumped: { jumps.append($0) })
        output.positionMs = 61_500
        await hear(Fixtures.together(status: "joined", joined: true, playing: true, position: 65_000, version: 3))
        XCTAssertEqual(output.seeks, [65_000])
        XCTAssertEqual(jumps, [-3_500])
    }

    func testAPlayerReportsItsSyncJumpToTheSession() async {
        let server = ServerEndpoint(userInput: "192.168.1.9")!
        let session = "/playback/sessions/\(UID.n(7))"
        transport.routes["POST /playback/sessions"] = (.created, Fixtures.stream())
        transport.routes["POST \(session)/events"] = (.ok, Fixtures.update("continue", Fixtures.stream()))
        let player = PlayerModel(
            client: server.client(token: "t", transport: transport), endpoint: server, profileId: 1,
            item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self), output: output,
            capabilities: FakeCapabilities())
        await player.start()
        output.positionMs = 65_000
        await player.syncJumped(driftMs: -3_500)
        let event = transport.json(.post, "\(session)/events")
        XCTAssertEqual(event?["kind"] as? String, "sync_jump")
        XCTAssertEqual(event?["driftMs"] as? Int, -3_500)
        XCTAssertEqual(event?["positionMs"] as? Int, 65_000)
        XCTAssertNil(player.error)
    }
}
