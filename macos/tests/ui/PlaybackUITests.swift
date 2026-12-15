import XCTest

final class PlaybackUITests: XCTestCase {
    func testPlaysAFixture() throws {
        let demo = try DemoConfiguration()
        let (server, email, password) = (demo.server, demo.email, demo.password)
        let app = XCUIApplication()
        app.launchArguments = ["--signed-out"]
        app.launch()

        let serverField = app.textFields["Server"]
        XCTAssertTrue(serverField.waitForExistence(timeout: 10))
        serverField.click()
        serverField.typeKey("a", modifierFlags: .command)
        serverField.typeText(server)
        app.textFields["Email"].click()
        // A server older than 0.40.0 answers plain http only and brings its warning once the field is left.
        let connect = app.buttons["Connect without encryption"]
        if connect.waitForExistence(timeout: 10) {
            connect.click()
            app.textFields["Email"].click()
        }
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].click()
        app.secureTextFields["Password"].typeText(password + "\r")

        let adult = app.buttons[demo.profile]
        XCTAssertTrue(app.staticTexts["Who’s watching?"].waitForExistence(timeout: 15))
        adult.click()

        let movies = app.outlines.staticTexts["Movies"]
        XCTAssertTrue(movies.waitForExistence(timeout: 15))
        movies.click()
        let title = app.scrollViews.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", demo.movie)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.click()
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        play.click()

        // macOS reports a menu button's accessibility label as its title.
        let pill = app.descendants(matching: .any)
            .matching(NSPredicate(format: "title BEGINSWITH 'Playback quality: '")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 30))
        XCTAssertTrue(
            ["Direct play", "Remux", "Audio transcode", "Transcode"].contains { pill.title.contains($0) }, pill.title)
    }
}
