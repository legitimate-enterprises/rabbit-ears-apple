import AppKit
import XCTest

/// The App Store set on this Mac, signed in to the demo server, in a 1440×900 window on a Retina display.
/// It signs the Mac app out of any other server and keeps its demo sign-in, so runs add no devices there.
/// `make screenshots-macos` runs it.
@MainActor
final class StoreScreenshots: XCTestCase {
    lazy var app = XCUIApplication()
    var window: XCUIElement { app.windows.firstMatch }

    func testStoreSet() throws {
        let demo = try DemoConfiguration()
        let shots = try ShotConfiguration()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"] + (try windowFrame())
        app.launch()
        showProfiles(demo, shots)
        XCTAssertEqual(window.frame.size, CGSize(width: 1440, height: 900), "the window is not 1440×900")

        for name in [demo.profile, shots.guest, "Ivy", "Leo"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 20), "Who’s watching lacks " + name)
        }
        XCTAssertTrue(app.staticTexts["This device is in The Riveras’s household."].exists)
        if shots.wants("05") { capture("05-whos-watching") }
        app.buttons[demo.profile].click()
        XCTAssertTrue(app.outlines.staticTexts["Home"].waitForExistence(timeout: 40), "the profile did not open")

        if shots.wants("01") {
            XCTAssertTrue(app.staticTexts[demo.movie].firstMatch.waitForExistence(timeout: 30))
            XCTAssertTrue(
                element(app, "label ENDSWITH ' left' OR value ENDSWITH ' left'").waitForExistence(timeout: 10),
                "no time left")
            Thread.sleep(forTimeInterval: 3)
            capture("01-home")
        }
        if shots.wants("02") || shots.wants("07") {
            app.open(URL(string: "rabbit-ears://item/" + shots.movieId)!)
            XCTAssertTrue(
                app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
                    .waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 2)
            if shots.wants("02") { capture("02-movie-details") }
            if shots.wants("07") { together(demo, shots) }
        }
        if shots.wants("06") {
            section("Stations")
            XCTAssertTrue(element(app, "label CONTAINS 'On now'").waitForExistence(timeout: 20), "no station on now")
            Thread.sleep(forTimeInterval: 3)
            capture("06-stations")
        }
        if shots.wants("04") { nowPlaying(shots) }
        if shots.wants("03") { player(shots) }
    }

    func together(_ demo: DemoConfiguration, _ shots: ShotConfiguration) {
        openMenu(
            app.menuButtons.matching(NSPredicate(format: "title == 'More'")).firstMatch, choosing: "Watch Together")
        XCTAssertTrue(app.buttons["Leave"].firstMatch.waitForExistence(timeout: 20), "no lobby")
        guard let id = joinAsGuest(movieId: shots.movieId, server: demo.server, token: shots.guestToken) else { return }
        defer { endTogether(id, server: demo.server, token: shots.guestToken) }
        XCTAssertTrue(
            element(app, "label CONTAINS '2 here' OR value CONTAINS '2 here'").waitForExistence(timeout: 20),
            "the guest is not in")
        XCTAssertTrue(
            element(app, "label CONTAINS %@ OR value CONTAINS %@", shots.guest, shots.guest).exists,
            "the lobby lacks the guest")
        Thread.sleep(forTimeInterval: 2)
        capture("07-watch-together")
    }

    func player(_ shots: ShotConfiguration) {
        // Home's Continue watching resumes the movie in this window; a play URL left the test unable to drive it.
        section("Home")
        let resume = app.buttons["Resume"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 20), "no Resume on Home")
        resume.click()
        let surface = window
        let pause = app.buttons["Pause"].firstMatch
        let deadline = Date().addingTimeInterval(45)
        while !pause.exists, Date() < deadline {
            surface.hover()
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(pause.exists, "the player never played")
        app.typeKey(" ", modifierFlags: [])
        Thread.sleep(forTimeInterval: 2)
        surface.hover()
        let seek = element(app, "label == 'Seek'")
        XCTAssertTrue(seek.waitForExistence(timeout: 5))
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.2)).hover()
        Thread.sleep(forTimeInterval: 1)
        captureStoreImage("03-player", of: surface, in: app, settle: false)
        app.typeKey(.escape, modifierFlags: [])
        Thread.sleep(forTimeInterval: 2)
    }

    func nowPlaying(_ shots: ShotConfiguration) {
        section("Music")
        let album = element(app, "label BEGINSWITH %@", shots.album)
        // Music opens on its songs; an album tile is there only when it opens on albums.
        if album.waitForExistence(timeout: 5) { album.click() }
        let song = element(app, "label BEGINSWITH %@ AND NOT (label BEGINSWITH 'Now playing')", shots.song)
        XCTAssertTrue(song.waitForExistence(timeout: 20))
        song.doubleClick()
        let mini = element(app, "label BEGINSWITH 'Now playing: '")
        XCTAssertTrue(mini.waitForExistence(timeout: 20), "the song did not play")
        mini.click()
        XCTAssertTrue(
            element(app, "label BEGINSWITH 'Playing from' OR value BEGINSWITH 'Playing from'").waitForExistence(
                timeout: 10))
        Thread.sleep(forTimeInterval: 3)
        capture("04-now-playing", settle: false)
        app.buttons["Stop"].firstMatch.click()
    }

    // MARK: Driving

    func capture(_ name: String, settle: Bool = true) {
        // The pointer parks off the window, so nothing shows its hover state.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.2)).hover()
        Thread.sleep(forTimeInterval: 1)
        captureStoreImage(name, of: window, in: app, settle: settle)
    }

    func section(_ name: String) {
        // The section's row comes before a sidebar heading of the same name.
        let row = app.outlines.staticTexts[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no sidebar row " + name)
        row.click()
        Thread.sleep(forTimeInterval: 2)
    }

    /// Who's watching on the demo server: signing in when the app holds no session, or one with another
    /// server, and switching profile when it opens browsing.
    func showProfiles(_ demo: DemoConfiguration, _ shots: ShotConfiguration) {
        let server = app.textFields["Server"]
        let picker = app.staticTexts["Who’s watching?"]
        let menu = app.menuButtons.matching(
            NSPredicate(format: "title BEGINSWITH 'Profile: ' OR label BEGINSWITH 'Profile: '")
        ).firstMatch
        let deadline = Date().addingTimeInterval(40)
        while !server.exists, !picker.exists, !menu.exists, Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        // The window's title is the page's, not the server's; the demo's profile name stands in for it.
        let onDemo = menu.exists && (menu.title + menu.label).contains("Profile: " + demo.profile)
        if !server.exists, !onDemo {
            if picker.exists {
                app.buttons["Not you? Sign in as someone else"].click()
            } else {
                openMenu(menu, choosing: "Sign out")
            }
            XCTAssertTrue(server.waitForExistence(timeout: 20), "did not sign out of " + window.title)
        }
        if server.exists {
            server.click()
            server.typeKey("a", modifierFlags: .command)
            server.typeText(demo.server)
            app.textFields["Email"].click()
            app.textFields["Email"].typeText(demo.email)
            app.secureTextFields["Password"].click()
            app.secureTextFields["Password"].typeText(demo.password + "\r")
        } else if menu.exists {
            openMenu(menu, choosing: "Switch profile")
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 30), "no Who’s watching")
    }

    /// A plain-styled SwiftUI menu ignores the accessibility press `click()` sends; a pointer click opens it.
    func openMenu(_ menu: XCUIElement, choosing item: String) {
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        Thread.sleep(forTimeInterval: 1)
        // Its items are not in the app's accessibility tree; the open menu takes them by typing.
        app.typeText(item)
        app.typeKey(.return, modifierFlags: [])
    }

    /// The main window's saved frame, as launch arguments: 1440×900 points centred on the main screen.
    func windowFrame() throws -> [String] {
        let screenInfo = try XCTUnwrap(NSScreen.main, "no screen")
        let visible = screenInfo.visibleFrame
        let left = Int(visible.minX + (visible.width - 1440) / 2)
        let bottom = Int(visible.minY + max(0, visible.height - 900) / 2)
        // AppKit matches a saved frame to a screen by the screen's full frame.
        let full = screenInfo.frame
        let screen = [full.minX, full.minY, full.width, full.height].map { String(Int($0)) }
        return ["-NSWindow Frame main", "\(left) \(bottom) 1440 900 " + screen.joined(separator: " ") + " "]
    }
}
