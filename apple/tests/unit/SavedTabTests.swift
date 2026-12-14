import Foundation
import XCTest

@testable import RabbitEarsKit

/// A tab the Mac or TV app saved under its title, or under the TV's former
/// key, still opens after the tabs are kept by raw value under one key.
final class SavedTabTests: XCTestCase {
    var defaults: UserDefaults!
    var suite: String!

    override func setUp() {
        suite = "SavedTabTests \(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testTheMacsTitlesBecomeRawValuesUnderTheSameKeys() {
        defaults.set("Songs", forKey: "music.tab")
        defaults.set("Channels", forKey: "youtube.tab")
        SavedTab.migrate(defaults)
        XCTAssertEqual(defaults.string(forKey: SavedTab.music), MusicTab.songs.rawValue)
        XCTAssertEqual(defaults.string(forKey: SavedTab.youTube), YouTubeTab.channels.rawValue)
    }

    func testTheTVsChipKeysMoveToTheTabKeys() {
        defaults.set("Stations", forKey: "music.chip")
        defaults.set("Unwatched", forKey: "youtube.chip")
        SavedTab.migrate(defaults)
        XCTAssertEqual(defaults.string(forKey: SavedTab.music), MusicTab.stations.rawValue)
        XCTAssertEqual(defaults.string(forKey: SavedTab.youTube), YouTubeTab.unwatched.rawValue)
        XCTAssertNil(defaults.object(forKey: "music.chip"))
        XCTAssertNil(defaults.object(forKey: "youtube.chip"))
    }

    func testAMovedTabStaysAndRunningAgainChangesNothing() {
        defaults.set(MusicTab.artists.rawValue, forKey: SavedTab.music)
        SavedTab.migrate(defaults)
        SavedTab.migrate(defaults)
        XCTAssertEqual(defaults.string(forKey: SavedTab.music), MusicTab.artists.rawValue)
        XCTAssertNil(defaults.object(forKey: SavedTab.youTube), "nothing saved, nothing made")
    }

    func testAValueNoTabHasIsLeftForTheDefaultAndTheOldKeyGoes() {
        defaults.set("Podcasts", forKey: "music.chip")
        SavedTab.migrate(defaults)
        XCTAssertNil(defaults.object(forKey: SavedTab.music))
        XCTAssertNil(defaults.object(forKey: "music.chip"))
    }

    func testRawValuesAreIdentifiersAndTitlesAreTheCopy() {
        XCTAssertEqual(MusicTab.allCases.map(\.rawValue), ["albums", "artists", "songs", "playlists", "stations"])
        XCTAssertEqual(YouTubeTab.allCases.map(\.rawValue), ["videos", "channels", "unwatched"])
        XCTAssertEqual(YouTubeTab.allCases.map(\.title), ["Videos", "Channels", "Unwatched"])
    }
}
