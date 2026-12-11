import XCTest

/// Uses the TV's password flow so device linking never needs manual approval.
@MainActor
final class PlaybackUITests: XCTestCase {
    func testBrowseAndPlayFixture() throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }

        showProfiles(app, demo)
        let profile = app.buttons[demo.profile]
        captureStoreImage("01-profiles", app: app)
        select(profile, in: app)
        let movies = app.buttons["section-movies"]
        XCTAssertTrue(movies.waitForExistence(timeout: 20))
        let title = app.staticTexts[demo.movie].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        captureStoreImage("02-home", app: app)
        select(movies, in: app)
        let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", demo.movie)).firstMatch
        select(tile, in: app)
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        captureStoreImage("03-movie-details", app: app)
        select(play, in: app)
        assertPlaybackStarted(in: app)
        assertHoldingRightScans(in: app)
        assertRelaunch(in: app, demo: demo)
    }

    /// A relaunch reaches the profiles, then Home with focus on its tab, once the launch's splash has lifted.
    private func assertRelaunch(in app: XCUIApplication, demo: DemoConfiguration) {
        app.terminate()
        app.launch()
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.staticTexts[demo.movie].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 5))
    }

    /// A click moves 10 s; held for 2 s, Right scans several times that.
    private func assertHoldingRightScans(in app: XCUIApplication) {
        let seek = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Seek'")).firstMatch
        if !seek.exists { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(seek.waitForExistence(timeout: 5))
        let before = seconds(seek)
        XCUIRemote.shared.press(.right, forDuration: 2)
        XCTAssertGreaterThanOrEqual(seconds(seek) - before, 40, "a held Right must scan, not move one step")
        XCTAssertTrue(app.staticTexts["Click to play from here · Back to return"].exists)
        XCUIRemote.shared.press(.select)
    }

    private func seconds(_ seek: XCUIElement) -> Double {
        ((seek.value as? String) ?? "").split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
    }
}
