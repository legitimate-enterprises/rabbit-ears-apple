import XCTest

@testable import RabbitEarsKit

/// Which of Preferences' sections and Account rows a profile sees, grouped as the pages draw them.
final class PreferencesLayoutTests: XCTestCase {
    func testWithDownloadsAndFriendsEverySectionShowsInOrder() {
        XCTAssertEqual(
            PreferencesLayout.sections(downloads: true, friends: true),
            [[.browsing, .playback, .downloads, .device], [.friends, .account]])
    }

    func testWithoutDownloadsOrFriendsTheirRowsGoAndTheirGroupsStay() {
        XCTAssertEqual(
            PreferencesLayout.sections(downloads: false, friends: false),
            [[.browsing, .playback, .device], [.account]])
        XCTAssertEqual(
            PreferencesLayout.sections(downloads: true, friends: false),
            [[.browsing, .playback, .downloads, .device], [.account]])
    }

    func testAnAdminSettingTheirOwnPinSeesEveryAccountRowButLeave() {
        XCTAssertEqual(
            PreferencesLayout.account(ownPin: true, admin: true, visiting: false),
            [[.password, .pin], [.admin], [.delete]])
    }

    func testANonAdminHasNoAdminGroup() {
        XCTAssertEqual(
            PreferencesLayout.account(ownPin: true, admin: false, visiting: false), [[.password, .pin], [.delete]])
    }

    func testAVisitorLeavesTheHouseholdInPlaceOfSettingAPin() {
        XCTAssertEqual(
            PreferencesLayout.account(ownPin: false, admin: true, visiting: true),
            [[.password, .leave], [.admin], [.delete]])
        XCTAssertEqual(
            PreferencesLayout.account(ownPin: false, admin: false, visiting: false), [[.password], [.delete]])
    }

    func testTitlesAreThePagesNames() {
        XCTAssertEqual(
            PreferencesSection.allCases.map(\.title),
            ["Browsing", "Playback", "Downloads", "This iPhone", "Friends", "Account"])
        XCTAssertEqual(
            [AccountRow.password, .pin, .admin, .leave, .delete].map(\.title),
            ["Password", "PIN", "Admin", "Leave this household", "Delete account"])
    }
}
