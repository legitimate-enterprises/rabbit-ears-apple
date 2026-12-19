import XCTest

/// The Now Playing chip and the music player's controls, through the real remote.
@MainActor
final class MusicUITests: XCTestCase {
    func testTheChipShowsOnEveryScreenClearOfThePageUnderIt() throws {
        let app = try playingFirstLight()
        defer { app.terminate() }
        let chip = nowPlayingChip(app)
        // The album's 440-point art sits 28 points above its title.
        let title = app.staticTexts["First Light"].firstMatch
        XCTAssertLessThanOrEqual(chip.frame.maxY, title.frame.minY - 468 + 2, "the chip covers the album's art")

        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["section-music"].waitForExistence(timeout: 10))
        select(app.buttons["section-home"], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "no chip on Home")
        XCTAssertEqual(chip.frame.midY, app.buttons["section-home"].frame.midY, accuracy: 10, "not level with the bar")

        select(app.buttons["section-movies"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Aurora'")).firstMatch, in: app)
        let movie = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Aurora'")).firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 15), "not on Aurora")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "no chip on a movie")
        // The title is level with the poster's top.
        XCTAssertLessThanOrEqual(chip.frame.maxY, movie.frame.minY, "the chip covers the movie's page")
    }

    func testTheTrackButtonsChangeTrackWhileLeftAndRightOnlyMoveFocus() throws {
        let app = try playingFirstLight()
        defer { app.terminate() }
        select(nowPlayingChip(app), in: app)
        let next = app.buttons["Next"]
        let previous = app.buttons["Previous"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "no Next button")
        XCTAssertTrue(previous.exists, "no Previous button")
        XCTAssertFalse(app.staticTexts["Click left or right to change track"].exists)
        let first = app.staticTexts["Opening"]
        XCTAssertTrue(first.waitForExistence(timeout: 10), "not playing the album's first song")

        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 2)
        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(first.exists, "left or right changed the track")

        // Down to the controls, then along them to their first button.
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1)
        for _ in 0..<8 where !previous.hasFocus {
            XCUIRemote.shared.press(.left)
            Thread.sleep(forTimeInterval: 1)
        }
        assertLitWhite(previous, "Previous")
        XCUIRemote.shared.press(.right)
        assertLitWhite(next, "Next")
        XCTAssertTrue(first.exists, "moving along the controls changed the track")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(first.wait(for: \.exists, toEqual: false, timeout: 10), "Next did not change the track")
        XCTAssertTrue(next.hasFocus, "changing track took focus off Next")

        let airPlay = app.buttons["AirPlay"]
        for _ in 0..<8 where !airPlay.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 1)
        }
        assertLitWhite(airPlay, "AirPlay")
    }

    private func nowPlayingChip(_ app: XCUIApplication) -> XCUIElement {
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now playing:'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "no Now Playing chip")
        return chip
    }

    /// The app's focus look, a white fill, shows above the button's icon.
    private func assertLitWhite(_ button: XCUIElement, _ name: String) {
        XCTAssertTrue(button.wait(for: \.hasFocus, toEqual: true, timeout: 5), "\(name) never took focus")
        Thread.sleep(forTimeInterval: 0.5)
        let shot = button.screenshot()
        var rgba = [UInt8](repeating: 0, count: 4)
        if let image = shot.image.cgImage,
            let pixel = image.cropping(to: CGRect(x: image.width / 2, y: image.height / 5, width: 1, height: 1))
        {
            rgba.withUnsafeMutableBytes { bytes in
                CGContext(
                    data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
        let brightness = Double(rgba.prefix(3).map(Int.init).reduce(0, +)) / (3 * 255)
        if brightness <= 0.85 { add(XCTAttachment(screenshot: shot)) }
        XCTAssertGreaterThan(brightness, 0.85, "\(name) under focus is not lit white")
    }

    /// The demo profile playing the fixtures' album from its page, opened from the Music tab, on Repeat one: each
    /// of its songs lasts 3 seconds, which would otherwise end the queue mid-test.
    private func playingFirstLight() throws -> XCUIApplication {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))
        select(app.buttons["section-music"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'First Light'")).firstMatch, in: app)
        // Paused before the album's last song ends, so the player stays open while Repeat is reached; started again
        // if a slow run lets the album end first.
        let next = app.buttons["Next"]
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now playing:'")).firstMatch
        for _ in 0..<3 where !next.exists {
            select(app.buttons["Play"], in: app)
            guard chip.waitForExistence(timeout: 20) else { continue }
            select(chip, in: app)
            if next.waitForExistence(timeout: 5) { XCUIRemote.shared.press(.playPause) }
        }
        XCTAssertTrue(next.exists, "the player did not open")
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1)
        let repeating = app.buttons["Repeat"]
        select(repeating, in: app)
        select(repeating, in: app)
        XCTAssertTrue(app.buttons["Repeat one"].waitForExistence(timeout: 5), "Repeat did not reach Repeat one")
        XCUIRemote.shared.press(.menu)
        // The album from its first song again, which now plays on.
        select(app.buttons["Play"], in: app)
        return app
    }
}
