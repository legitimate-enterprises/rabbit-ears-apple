import XCTest

@testable import RabbitEarsKit

/// Which of Preferences' sections a profile sees, grouped as the page draws them.
final class PreferencesLayoutTests: XCTestCase {
    func testWithDownloadsHouseholdAndFriendsEverySectionShowsInOrder() {
        XCTAssertEqual(
            PreferencesLayout.sections(kid: false, downloads: true, household: true, friends: true),
            [
                [.browsing, .playback, .downloads, .device], [.household, .friends, .account],
                [.whatsNew, .troubleshooting],
            ])
    }

    func testWithoutDownloadsHouseholdOrFriendsTheirRowsGoAndTheirGroupsStay() {
        XCTAssertEqual(
            PreferencesLayout.sections(kid: false, downloads: false, household: false, friends: false),
            [[.browsing, .playback, .device], [.account], [.whatsNew, .troubleshooting]])
        XCTAssertEqual(
            PreferencesLayout.sections(kid: false, downloads: true, household: false, friends: false),
            [[.browsing, .playback, .downloads, .device], [.account], [.whatsNew, .troubleshooting]])
        XCTAssertEqual(
            PreferencesLayout.sections(kid: false, downloads: false, household: true, friends: false),
            [[.browsing, .playback, .device], [.household, .account], [.whatsNew, .troubleshooting]])
    }

    func testAKidHasTheirPlaybackAlone() {
        XCTAssertEqual(
            PreferencesLayout.sections(kid: true, downloads: true, household: true, friends: true), [[.playback]])
    }

    func testTitlesAreThePagesNames() {
        XCTAssertEqual(
            PreferencesSection.allCases.map(\.title),
            [
                "Browsing", "Playback", "Downloads", "This iPhone", "Household", "Friends", "Account",
                "What\u{2019}s new", "Troubleshooting",
            ])
    }
}
