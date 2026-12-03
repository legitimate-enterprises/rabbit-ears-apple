import XCTest

@testable import RabbitEarsKit

/// Which Account rows a profile sees, grouped as the iOS page draws them.
final class AccountRowsTests: XCTestCase {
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

    func testTitlesAreTheRowsNamesAndOnlyLeavingAndDeletingAreDestructive() {
        let rows: [AccountRow] = [.password, .pin, .admin, .leave, .delete]
        XCTAssertEqual(rows.map(\.title), ["Password", "PIN", "Admin", "Leave this household", "Delete account"])
        XCTAssertEqual(rows.filter(\.isDestructive), [.leave, .delete])
    }
}
