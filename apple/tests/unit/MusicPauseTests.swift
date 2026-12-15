import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

private func session(_ number: Int) -> String { "/playback/sessions/\(UID.n(number))" }

extension MusicPlayerTests {
    private func positionReports() -> [Bool?] {
        transport.sent.filter { $0.method == .put && $0.path == "\(session(1))/position" }.map {
            ((try? JSONSerialization.jsonObject(with: Data($0.body.utf8))) as? [String: Any])?["paused"] as? Bool
        }
    }

    func testAPausedSongReportsOnceAndResumesTheTenSecondReport() async {
        await player.play(Fixtures.songs(1), source: "")
        await player.tick()
        XCTAssertEqual(positionReports(), [false])
        await player.pause()
        await player.tick()
        await player.tick()
        XCTAssertEqual(positionReports(), [false, true], "one report for the pause, none while it lasts")
        await player.resume()
        await player.tick()
        XCTAssertEqual(positionReports(), [false, true, true, false], "resume reports before it plays")
    }

    func testAnInterruptionReportsThePauseOnceAndTheTicksStayQuiet() async {
        await player.play(Fixtures.songs(1), source: "")
        output.pause()
        await player.interrupted(.began)
        await player.tick()
        await player.interrupted(.began)
        XCTAssertEqual(positionReports(), [true])
    }
}
