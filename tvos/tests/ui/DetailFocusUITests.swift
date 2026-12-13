import XCTest

/// Focus on a detail page moves back up to the controls from the rows below them, whichever tile it is on.
@MainActor
final class DetailFocusUITests: XCTestCase {
    func testUpFromMoreFromChannelReturnsToTheVideosControls() throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))

        select(app.buttons["section-youTube"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Building a Bench'")).firstMatch, in: app)
        let more = app.staticTexts["More from Workbench Weekly"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), "not on a video of Workbench Weekly")
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))

        // The row's one tile is left of the controls, so Down from them skips it; Up from the shelf below finds it.
        if !inRow(focused(in: app), below: more) {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 1)
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(inRow(focused(in: app), below: more), "never reached the row")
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
