import XCTest

/// Exercises the real sign-in, profile, catalog and video-player boundaries.
@MainActor
final class PlaybackUITests: XCTestCase {
    func testBrowseAndPlayFixture() throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }

        let server = app.textFields["Server"]
        XCTAssertTrue(server.waitForExistence(timeout: 15))
        server.tap()
        server.typeText(demo.server)
        // The demo server answers TLS with its own key, so no warning follows leaving the field.
        leaveServerField(in: app)
        app.textFields["Email"].typeText(demo.email)
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText(demo.password + "\n")

        // iOS offers to save the password just typed, over the whole app and some seconds after
        // sign-in. Nothing under the offer takes a tap, so it is declined before any tap it
        // covers, and once more after the profile, where it most often shows. The offer is
        // Safari's view service's, and its Not Now is not a button to XCTest.
        let offer = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
        let decline = offer.descendants(matching: .any)["Not Now"].firstMatch
        func tap(_ element: XCUIElement) {
            let deadline = Date().addingTimeInterval(15)
            while !element.isHittable, Date() < deadline {
                if decline.waitForExistence(timeout: 0.5) { decline.tap() }
            }
            element.tap()
        }

        let profile = app.buttons[demo.profile]
        XCTAssertTrue(profile.waitForExistence(timeout: 20))
        tap(profile)
        let movies = app.tabBars.buttons["Movies"]
        // The offer can rise between the reading and the tap and take the tap, so the profile
        // is tapped again once the offer is declined.
        let home = Date().addingTimeInterval(40)
        while !movies.waitForExistence(timeout: 2), Date() < home {
            if decline.exists { decline.tap() }
            if profile.exists, profile.isHittable { profile.tap() }
        }
        XCTAssertTrue(movies.exists)
        if decline.waitForExistence(timeout: 8) { decline.tap() }
        let title = app.staticTexts[demo.movie].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        tap(movies)
        assertSelecting(in: app, tap: tap)
        tap(title)
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        assertTabsKeepTheirPlace(in: app, movies: movies, details: play, tap: tap)
        tap(title)
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        tap(play)
        assertPlaybackStarted(in: app)

        // Off the play button, on the video itself.
        let video = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let quality = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Playback quality: '")).firstMatch
        let menu = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Only for non-English'")).firstMatch
        // From controls just brought back, so they cannot fade before the tap lands.
        XCTAssertTrue(quality.waitForNonExistence(timeout: 10), "the controls fade while the video plays")
        video.tap()
        app.buttons["Subtitles"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        // Open for longer than the controls wait before they fade.
        Thread.sleep(forTimeInterval: 4)
        XCTAssertTrue(menu.exists)
        video.tap()
        XCTAssertFalse(menu.exists)
        XCTAssertTrue(quality.waitForNonExistence(timeout: 10), "the controls fade once a closed menu leaves them idle")
        assertChaptersThenRelaunch(in: app, video: video, showing: demo.movie)
    }

    /// A relaunch opens on Home as the profile just used, once the launch's splash has lifted.
    /// A hosted runner's simulator can take longer than the app waits for a server, so a
    /// check that found nothing is asked again.
    private func leaveServerField(in app: XCUIApplication) {
        app.textFields["Email"].tap()
        let checking = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Checking'")).firstMatch
        let again = app.buttons["Try Again"]
        for _ in 0..<4 {
            _ = checking.waitForNonExistence(timeout: 30)
            guard again.exists else { return }
            again.tap()
        }
    }

    private func assertChaptersThenRelaunch(in app: XCUIApplication, video: XCUICoordinate, showing movie: String) {
        assertChapters(in: app, video: video)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts[movie].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.tabBars.buttons["Movies"].isHittable)
    }

    private func assertChapters(in app: XCUIApplication, video: XCUICoordinate) {
        assertChapterGap(in: app, video: video)
        assertChapterSteps(in: app)
    }

    /// Another tab and back shows the details left open there; choosing the tab in view again goes back to its
    /// first page, which has Select.
    private func assertTabsKeepTheirPlace(
        in app: XCUIApplication, movies: XCUIElement, details: XCUIElement, tap: (XCUIElement) -> Void
    ) {
        tap(app.tabBars.buttons["Home"])
        XCTAssertTrue(app.tabBars.buttons["Home"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        tap(movies)
        XCTAssertTrue(details.waitForExistence(timeout: 5), "Movies did not show the details left open")
        tap(movies)
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 5), "choosing Movies again kept the details")
        XCTAssertFalse(details.exists)
    }

    private func assertSelecting(in app: XCUIApplication, tap: (XCUIElement) -> Void) {
        tap(app.buttons["Select"])
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Select starts selecting")
        done.tap()
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 5), "Done ends it")
    }

    /// Aurora's last chapter starts at 1:00 of its 1:30, two thirds along the bar. Paused before
    /// playback gets there, so the knob is clear of it.
    private func assertChapterGap(in app: XCUIApplication, video: XCUICoordinate) {
        video.tap()
        app.buttons["Pause"].tap()
        let bar = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Seek'")).firstMatch.frame
        let gap = CGPoint(x: bar.minX + bar.width * 2 / 3, y: bar.midY)
        let shot = app.screenshot().image
        XCTAssertLessThan(
            brightness(of: shot, at: gap) + 0.1, brightness(of: shot, at: CGPoint(x: gap.x + 6, y: gap.y)),
            "a dark gap across the bar where the chapter starts")
    }

    /// From paused, so each move lands on a chapter's start and stays there.
    private func assertChapterSteps(in app: XCUIApplication) {
        let line = app.buttons["Chapters"]
        let previous = app.buttons["Previous chapter"]
        let next = app.buttons["Next chapter"]
        line.tap()
        let row = { (label: String) in
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        }
        XCTAssertTrue(row("1 · Northern Lights").waitForExistence(timeout: 5), "the list names each chapter")
        XCTAssertTrue(row("Chapter 2").exists, "an untitled chapter by its number")
        row("1 · Northern Lights").tap()
        XCTAssertTrue(row("1 · Northern Lights").waitForNonExistence(timeout: 5), "a choice closes the list")
        wait(line, reads: "1 · Northern Lights")
        XCTAssertFalse(previous.isEnabled, "nothing before the first chapter’s first 3 s")
        next.tap()
        wait(line, reads: "Chapter 2")
        next.tap()
        wait(line, reads: "3 · The Way Home")
        XCTAssertFalse(next.isEnabled, "nothing after the last chapter")
        previous.tap()
        wait(line, reads: "Chapter 2")
    }

    private func wait(_ element: XCUIElement, reads value: String) {
        wait(for: [expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)], timeout: 15)
    }

    private func brightness(of image: UIImage, at point: CGPoint) -> CGFloat {
        let pixel = CGRect(x: point.x * image.scale, y: point.y * image.scale, width: 1, height: 1)
        var rgba = [UInt8](repeating: 0, count: 4)
        rgba.withUnsafeMutableBytes { bytes in
            guard let cropped = image.cgImage?.cropping(to: pixel),
                let context = CGContext(
                    data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return }
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return CGFloat(Int(rgba[0]) + Int(rgba[1]) + Int(rgba[2])) / (3 * 255)
    }
}
