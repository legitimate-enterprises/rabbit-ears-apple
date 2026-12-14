import Foundation
import MediaPlayer
import XCTest

@testable import RabbitEarsKit

@MainActor
final class StationNowPlayingTests: XCTestCase {
    private let skips = VideoTransport(back: ._10, forward: ._30)
    private let station: Station = Fixtures.decode(Fixtures.bigScreen)
    /// 20 minutes into The Lantern Keeper, which runs 14:00 to 15:52.
    private let twenty = ISO8601DateFormatter().date(from: "2026-11-15T14:20:00Z")!

    func testAVideoStationShowsTheProgramOnByTheStationsClock() throws {
        let info = try XCTUnwrap(skips.station(station, at: twenty))
        let values = SystemNowPlayingCenter.values(info)
        XCTAssertEqual(values[MPMediaItemPropertyTitle] as? String, "The Lantern Keeper")
        XCTAssertEqual(values[MPMediaItemPropertyArtist] as? String, "The Big Screen")
        XCTAssertEqual(values[MPMediaItemPropertyPlaybackDuration] as? Double, 6_720)
        XCTAssertEqual(values[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 1_200)
        XCTAssertEqual(values[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1)
        XCTAssertEqual(values[MPNowPlayingInfoPropertyMediaType] as? UInt, MPNowPlayingInfoMediaType.video.rawValue)
        XCTAssertEqual(info.artworkItemId, .n(20))
        XCTAssertTrue(info.stopOnly)

        var offAir = station
        offAir.onAir.now = nil
        XCTAssertNil(skips.station(offAir, at: twenty), "off the air nothing is playing")
    }

    func testAVideoStationOffersOnlyStop() throws {
        let center = SystemNowPlayingCenter { _ in nil }
        let commands = MPRemoteCommandCenter.shared()
        center.show(try XCTUnwrap(skips.station(station, at: twenty)))
        XCTAssertTrue(commands.stopCommand.isEnabled)
        for command in [
            commands.skipBackwardCommand, commands.skipForwardCommand, commands.togglePlayPauseCommand,
            commands.pauseCommand, commands.changePlaybackPositionCommand, commands.nextTrackCommand,
        ] {
            XCTAssertFalse(command.isEnabled)
        }
        center.show(nil)
    }

    func testStopLeavesTheStationAndNothingElseActs() async throws {
        let center = FakeNowPlaying()
        var stops = 0
        let showing = Task {
            await center.showStation({ self.skips.station(self.station, at: self.twenty) }, stop: { stops += 1 })
        }
        for _ in 0..<250 where center.shown.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(center.shown.first??.title, "The Lantern Keeper")
        for command in [RemoteCommand.pause, .toggle, .skip(seconds: 10), .seek(ms: 0), .next] {
            center.onCommand?(command)
        }
        XCTAssertEqual(stops, 0)
        center.onCommand?(.stop)
        XCTAssertEqual(stops, 1)
        showing.cancel()
        await showing.value
    }
}
