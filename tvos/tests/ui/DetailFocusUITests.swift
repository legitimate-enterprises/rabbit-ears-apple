import XCTest

/// Focus on a detail page moves back up to the controls from the rows below them, whichever tile it is on.
@MainActor
final class DetailFocusUITests: XCTestCase {
    func testUpFromTheRowUnderAVideosControlsReturnsToThem() throws {
        let app = try signedIn()
        defer { app.terminate() }
        select(app.buttons["section-youTube"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Building a Bench'")).firstMatch, in: app)
        let next = app.staticTexts["Next video"]
        XCTAssertTrue(next.waitForExistence(timeout: 15), "not on a video with a next one")
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(play.wait(for: \.hasFocus, toEqual: true, timeout: 10))

        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(inRow(focused(in: app), below: next), "Down from the controls did not reach the next video")
        up(to: play, in: app)
    }

    func testUpFromAnArtistsAlbumsReturnsToTheControls() throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))

        select(app.buttons["section-music"], in: app)
        // The Music tab lists albums; the album's artist link opens the artist.
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'First Light'")).firstMatch, in: app)
        select(app.buttons["The Example Band"], in: app)
        let albums = app.staticTexts["Albums"]
        XCTAssertTrue(albums.waitForExistence(timeout: 15), "not on an artist with albums")
        let play = app.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))

        for _ in 0..<4 where !focused(in: app).label.contains("First Light") {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(focused(in: app).label.contains("First Light"), "never reached the albums")
        up(to: play, in: app)
    }

    func testAVideoOpensOnPlayAndUpFromTheRowsShowsItsWholeHeader() throws {
        let app = try signedIn()
        defer { app.terminate() }
        select(app.buttons["section-youTube"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Building a Bench'")).firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["More from Workbench Weekly"].waitForExistence(timeout: 15))
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(
            play.wait(for: \.hasFocus, toEqual: true, timeout: 10), "opened on '\(focused(in: app).label)', not Play")

        // Down to the last row, which scrolls the header away, then Up to the controls.
        var at = focused(in: app).frame
        for _ in 0..<6 {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 1)
            let next = focused(in: app).frame
            if next == at { break }
            at = next
        }
        let onControls = { abs(self.focused(in: app).frame.midY - play.frame.midY) < 20 }
        for _ in 0..<6 where !onControls() {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(onControls(), "Up never reached the controls")
        Thread.sleep(forTimeInterval: 1)
        // The title is level with the art's top, so both show whole once it is below the top margin.
        let title = app.staticTexts["Building a Bench"].firstMatch
        XCTAssertGreaterThanOrEqual(title.frame.minY, 40, "the header stayed cut off at the top")
    }

    func testAnEpisodeOpensOnPlay() throws {
        let app = try signedIn()
        defer { app.terminate() }
        select(app.buttons["section-tv"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'The Guild'")).firstMatch, in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Season 1'")).firstMatch, in: app)
        // The season opens on its episode to play.
        let episode = app.buttons.matching(NSPredicate(format: "label CONTAINS '1. '")).firstMatch
        XCTAssertTrue(episode.wait(for: \.hasFocus, toEqual: true, timeout: 15), "the season did not open on it")
        XCUIRemote.shared.press(.select)
        // An episode's eyebrow links to its show and season above the controls.
        XCTAssertTrue(app.buttons["Season 1"].waitForExistence(timeout: 15), "not on the episode")
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(
            play.wait(for: \.hasFocus, toEqual: true, timeout: 10), "opened on '\(focused(in: app).label)', not Play")
    }

    /// The demo profile's Home, with focus on its tab.
    private func signedIn() throws -> XCUIApplication {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))
        return app
    }

    /// The row's tiles, which focus enlarges, are under its heading.
    private func inRow(_ element: XCUIElement, below heading: XCUIElement) -> Bool {
        abs(element.frame.minY - heading.frame.maxY) < 150
    }

    /// One Up reaches a button on the controls' row.
    private func up(to controls: XCUIElement, in app: XCUIApplication) {
        XCUIRemote.shared.press(.up)
        Thread.sleep(forTimeInterval: 1.5)
        let reached = focused(in: app)
        XCTAssertEqual(
            reached.frame.midY, controls.frame.midY, accuracy: 20,
            "Up from the row left focus on '\(reached.label)', not the controls")
    }
}
