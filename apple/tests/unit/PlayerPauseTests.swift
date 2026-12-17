import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

private func session(_ number: Int) -> String { "/playback/sessions/\(UID.n(number))" }

extension PlayerModelTests {
    private func positionReports() -> [Bool?] {
        transport.sent.filter { $0.method == .put && $0.path == "\(session(7))/position" }.map {
            ((try? JSONSerialization.jsonObject(with: Data($0.body.utf8))) as? [String: Any])?["paused"] as? Bool
        }
    }

    private var throughputReports: Int { transport.paths(.put).filter { $0 == "\(session(7))/throughput" }.count }

    func testAPausedPlayerReportsItsPauseOnceAndTicksStayQuietUntilItPlaysAgain() async {
        await model.start()
        output.pause()
        await model.tick()
        await model.tick()
        XCTAssertEqual(positionReports(), [true], "one report for the pause, from the tick when the toggle sent none")
        XCTAssertEqual(throughputReports, 0)
        output.play()
        await model.tick()
        XCTAssertEqual(positionReports(), [true, false])
        XCTAssertEqual(throughputReports, 0, "the tick that finds it playing again only checks the session")
        await model.tick()
        XCTAssertEqual(throughputReports, 1)
    }

    func testAPauseTheToggleReportedIsNotReportedAgainByATick() async {
        await model.start()
        output.pause()
        await model.reportPosition()
        await model.tick()
        XCTAssertEqual(positionReports(), [true])
        XCTAssertEqual(throughputReports, 0)
    }

    func testPlayingAfterTheServerEndedThePausedSessionStartsANewOneAtThePosition() async throws {
        await model.start(audioTrackId: 3, editionId: 4)
        output.positionMs = 61_000
        output.pause()
        await model.tick()
        transport.routes["PUT \(session(7))/position"] = (.notFound, Fixtures.error("not_found"))
        output.play()
        await model.tick()
        let starts = transport.sent.filter { $0.method == .post && $0.path == "/playback/sessions" }
        XCTAssertEqual(starts.count, 2)
        let body = try XCTUnwrap(
            (try? JSONSerialization.jsonObject(with: Data(try XCTUnwrap(starts.last).body.utf8))) as? [String: Any])
        XCTAssertEqual(body["positionMs"] as? Int, 61_000)
        XCTAssertEqual(body["audioTrackId"] as? String, "\(UID.n(3))")
        XCTAssertEqual(body["editionId"] as? String, "\(UID.n(4))")
        XCTAssertEqual(output.loaded.count, 2)
        XCTAssertNil(model.error)
    }

    func testResumeAfterTheServerEndedThePausedSessionStartsANewOneAtThePositionBeforeItPlays() async throws {
        await model.start(audioTrackId: 3, editionId: 4)
        output.positionMs = 61_000
        output.pause()
        await model.reportPosition()
        transport.routes["PUT \(session(7))/position"] = (.notFound, Fixtures.error("not_found"))
        model.pausedSince = Date(timeIntervalSinceNow: -60)
        await model.resume()
        XCTAssertEqual(positionReports(), [true, false], "resume reports before it plays")
        let starts = transport.sent.filter { $0.method == .post && $0.path == "/playback/sessions" }
        XCTAssertEqual(starts.count, 2, "the new session starts in resume, not on a tick 10 s later")
        let body = try XCTUnwrap(
            (try? JSONSerialization.jsonObject(with: Data(try XCTUnwrap(starts.last).body.utf8))) as? [String: Any])
        XCTAssertEqual(body["positionMs"] as? Int, 61_000)
        XCTAssertEqual(output.loaded.count, 2)
        XCTAssertFalse(output.isPaused)
        XCTAssertNil(model.error)
    }
    func testResumeAfterAShortPausePlaysWithoutAskingTheServer() async {
        await model.start()
        output.pause()
        await model.reportPosition()
        await model.resume()
        XCTAssertFalse(output.isPaused)
        XCTAssertEqual(positionReports(), [true], "the next tick ends the pause")
        await model.tick()
        XCTAssertEqual(positionReports(), [true, false])
    }
}
