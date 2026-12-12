import XCTest

@testable import RabbitEarsKit

/// Preferences' top level: its sections in order, each with what it is set to now.
final class PreferencesSectionTests: XCTestCase {
    private let off = ProfileMemory(remember: false, skipPin: false)

    func testTheSectionsInOrder() {
        XCTAssertEqual(
            PreferencesSection.allCases, [.browsing, .playback, .thisAppleTV, .household, .whatsNew, .troubleshooting])
        XCTAssertEqual(
            PreferencesSection.allCases.map(\.title),
            ["Browsing", "Playback", "This Apple TV", "Household", "What\u{2019}s new", "Troubleshooting"])
    }

    func testAnAdultSeesEverySectionHouseholdWhereThereIsOneAndAKidOnlyPlayback() {
        XCTAssertEqual(PreferencesSection.shown(kid: false, household: true), PreferencesSection.allCases)
        XCTAssertEqual(
            PreferencesSection.shown(kid: false, household: false),
            [.browsing, .playback, .thisAppleTV, .whatsNew, .troubleshooting])
        XCTAssertEqual(PreferencesSection.shown(kid: true, household: true), [.playback])
    }

    func testBrowsingSaysWhetherKidsContentIsHiddenForAnAdult() {
        var adult = Fixtures.decode(Fixtures.adult, as: Account.self)
        adult.hideKidsContent = true
        XCTAssertEqual(PreferencesSection.browsing.summary(of: adult, memory: off), "Kids\u{2019} content hidden")
        adult.hideKidsContent = nil
        XCTAssertEqual(PreferencesSection.browsing.summary(of: adult, memory: off), "Kids\u{2019} content shown")
    }

    func testBrowsingSaysNothingOfKidsContentForAKid() {
        var kid = Fixtures.decode(Fixtures.kid, as: Account.self)
        kid.hideKidsContent = true
        XCTAssertNil(PreferencesSection.browsing.summary(of: kid, memory: off))
    }

    func testPlaybackNamesEachDirectionsAmount() {
        var adult = Fixtures.decode(Fixtures.adult, as: Account.self)
        adult.skipForwardSeconds = ._30
        adult.skipBackSeconds = ._10
        XCTAssertEqual(PreferencesSection.playback.summary(of: adult, memory: off), "30 s ahead, 10 s back")
        adult.skipForwardSeconds = nil
        adult.skipBackSeconds = ._60
        XCTAssertEqual(PreferencesSection.playback.summary(of: adult, memory: off), "10 s ahead, 60 s back")
    }

    func testThisAppleTVSaysWhetherItRemembersTheProfile() {
        let adult = Fixtures.decode(Fixtures.adult, as: Account.self)
        XCTAssertEqual(PreferencesSection.thisAppleTV.summary(of: adult, memory: off), "Remember profile off")
        XCTAssertEqual(
            PreferencesSection.thisAppleTV.summary(of: adult, memory: .init(remember: true, skipPin: true)),
            "Remember profile on")
    }

    func testWithoutAProfileOnlyThisAppleTVAndWhatsNewSayAnything() {
        XCTAssertNil(PreferencesSection.browsing.summary(of: nil, memory: off))
        XCTAssertNil(PreferencesSection.playback.summary(of: nil, memory: off))
        XCTAssertEqual(PreferencesSection.thisAppleTV.summary(of: nil, memory: off), "Remember profile off")
        XCTAssertEqual(PreferencesSection.whatsNew.summary(of: nil, memory: off), Changelog.version)
        XCTAssertNil(PreferencesSection.troubleshooting.summary(of: nil, memory: off))
    }
}
