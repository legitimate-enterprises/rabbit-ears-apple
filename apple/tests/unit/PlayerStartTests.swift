import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class PlayerStartTests: XCTestCase {
    func testARequestStartsItsTrackEditionAndPosition() async throws {
        let transport = RoutingTransport(["POST /playback/sessions": (.created, Fixtures.stream(position: 90_000))])
        let server = ServerEndpoint(userInput: "192.168.1.9")!
        let item = Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self)
        let output = FakeOutput()
        let model = PlayerModel(
            client: server.client(token: "t", transport: transport), endpoint: server, profileId: 2, item: item,
            output: output, capabilities: FakeCapabilities())
        await model.start(PlayRequest(item: item, audioTrackId: 3, editionId: 6, positionMs: 90_000))
        let body = try XCTUnwrap(transport.json(.post, "/playback/sessions"))
        XCTAssertEqual(body["audioTrackId"] as? String, "\(UID.n(3))")
        XCTAssertEqual(body["editionId"] as? String, "\(UID.n(6))")
        XCTAssertEqual(body["positionMs"] as? Int, 90_000)
        XCTAssertEqual(output.loaded.count, 1)
    }

    private struct Rig {
        let model: PlayerModel
        let output: FakeOutput
        let transport: RoutingTransport
    }

    private func rig(window: Duration, started: Bool) -> Rig {
        let transport = RoutingTransport([
            "POST /playback/sessions": (.created, Fixtures.stream(position: 0)),
            "PUT \(sessionPath)/position": (.noContent, ""),
            "POST \(sessionPath)/events": (
                .ok, Fixtures.update("restart", Fixtures.stream(url: "/api/v2/streams/k4/1/master.m3u8"))
            ),
            "DELETE \(sessionPath)": (.noContent, ""),
        ])
        let server = ServerEndpoint(userInput: "192.168.1.9")!
        let output = FakeOutput()
        output.hasStarted = started
        let model = PlayerModel(
            client: server.client(token: "t", transport: transport), endpoint: server, profileId: 2,
            item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self), output: output,
            capabilities: FakeCapabilities(), startWindow: window)
        return Rig(model: model, output: output, transport: transport)
    }

    private var sessionPath: String { "/playback/sessions/\(UID.n(7))" }

    func testALoadWithNoFirstFrameFailsOverToTheNextEntry() async throws {
        let run = rig(window: .milliseconds(50), started: false)
        await run.model.start()
        try await until("the late start is reported") { run.transport.json(.post, "\(sessionPath)/events") != nil }
        let event = try XCTUnwrap(run.transport.json(.post, "\(sessionPath)/events"))
        XCTAssertEqual(event["kind"] as? String, "client_failure")
        XCTAssertEqual(event["reason"] as? String, "Playback did not start within 30 s")
        try await until("the next entry loads") { run.output.loaded.count == 2 }
    }

    func testAPausedLoadWithNoFirstFrameFailsToo() async throws {
        let run = rig(window: .milliseconds(50), started: false)
        await run.model.start()
        run.output.pause()
        try await until("the late start is reported") { run.transport.json(.post, "\(sessionPath)/events") != nil }
    }

    func testALoadThatShowedAFrameIsNotFailed() async throws {
        let run = rig(window: .milliseconds(50), started: true)
        await run.model.start()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(run.transport.json(.post, "\(sessionPath)/events"))
    }

    func testAClosedPlayerIsNotFailed() async throws {
        let run = rig(window: .milliseconds(100), started: false)
        await run.model.start()
        await run.model.stop()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(run.transport.json(.post, "\(sessionPath)/events"))
    }
}
