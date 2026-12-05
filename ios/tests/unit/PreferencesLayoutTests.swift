import XCTest

@testable import RabbitEarsKit

/// Which of Preferences' sections a profile sees, grouped as the page draws them.
final class PreferencesLayoutTests: XCTestCase {
    func testWithDownloadsAndFriendsEverySectionShowsInOrder() {
        XCTAssertEqual(
            PreferencesLayout.sections(downloads: true, friends: true),
            [[.browsing, .playback, .downloads, .device], [.friends, .account], [.whatsNew]])
    }

    func testWithoutDownloadsOrFriendsTheirRowsGoAndTheirGroupsStay() {
        XCTAssertEqual(
            PreferencesLayout.sections(downloads: false, friends: false),
            [[.browsing, .playback, .device], [.account], [.whatsNew]])
        XCTAssertEqual(
            PreferencesLayout.sections(downloads: true, friends: false),
            [[.browsing, .playback, .downloads, .device], [.account], [.whatsNew]])
    }

    func testTitlesAreThePagesNames() {
        XCTAssertEqual(
            PreferencesSection.allCases.map(\.title),
            ["Browsing", "Playback", "Downloads", "This iPhone", "Friends", "Account", "What\u{2019}s new"])
    }
}
