import XCTest

/// The App Store set on an iPhone or iPad, signed in to the demo server. `make screenshots` runs it.
@MainActor
final class StoreScreenshots: XCTestCase {
    lazy var app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testStoreSet() throws {
        let demo = try DemoConfiguration()
        let shots = try ShotConfiguration()
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signIn(demo)

        if shots.wants("05") {
            // A launch that restores the profile can show Who's watching for a moment first.
            let menu = element(app, "label BEGINSWITH 'Profile: '")
            if menu.waitForExistence(timeout: 10) {
                tap(menu, "profile menu")
                tap(button("Switch profile"), "Switch profile")
            }
            for name in [demo.profile, shots.guest, "Ivy", "Leo"] {
                XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 20), "Who’s watching lacks " + name)
            }
            let noun = element(app, "label BEGINSWITH 'This ' AND label CONTAINS 'household'")
            XCTAssertTrue(noun.exists && noun.label.hasPrefix("This \(UIDevice.current.model) "), noun.label)
            capture("05-whos-watching")
        }
        chooseProfile(demo.profile)

        if shots.wants("01") {
            home()
            XCTAssertTrue(app.staticTexts[demo.movie].firstMatch.waitForExistence(timeout: 30))
            XCTAssertTrue(element(app, "label ENDSWITH ' left'").waitForExistence(timeout: 10), "no time left")
            XCTAssertFalse(element(app, "label BEGINSWITH 'Now playing: '").exists, "the miniplayer shows")
            Thread.sleep(forTimeInterval: 3)
            capture("01-home")
        }
        if shots.wants("02") {
            fromHome("Details")
            XCTAssertTrue(
                app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
                    .waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 2)
            capture("02-movie-details")
        }
        if shots.wants("03") { player(shots) }
        if shots.wants("06") { stations() }
        if shots.wants("07") { together(demo, shots) }
        if shots.wants("04") { nowPlaying(shots) }
    }

    // MARK: Shots

    func player(_ shots: ShotConfiguration) {
        fromHome("Resume")
        let seek = element(app, "label == 'Seek'")
        let pause = button("Pause")
        // Paused as soon as it plays, near the resume position.
        let deadline = Date().addingTimeInterval(45)
        while !pause.exists, Date() < deadline {
            reveal()
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(pause.exists, "the player never played")
        tap(pause, "Pause")
        Thread.sleep(forTimeInterval: 2)
        if !seek.exists { reveal() }
        XCTAssertTrue(seek.waitForExistence(timeout: 5))
        XCTAssertTrue((seek.value as? String)?.hasPrefix("2:") == true, "not near 2:48: \(seek.value ?? "")")
        Thread.sleep(forTimeInterval: 1)
        capture("03-player", settle: false)
        tap(button("Back"), "player Back")
        Thread.sleep(forTimeInterval: 2)
    }

    func stations() {
        if pad {
            nav("Stations")
        } else {
            tap(app.tabBars.buttons["Movies"], "Movies")
            tap(button("Stations"), "Stations chip")
        }
        XCTAssertTrue(app.staticTexts["Blender Cinema"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(element(app, "label CONTAINS 'On now'").waitForExistence(timeout: 10), "no station on now")
        Thread.sleep(forTimeInterval: 3)
        capture("06-stations")
    }

    func together(_ demo: DemoConfiguration, _ shots: ShotConfiguration) {
        fromHome("Details")
        tap(button("More"), "details More")
        tap(button("Watch Together"), "Watch Together")
        XCTAssertTrue(element(app, "label BEGINSWITH 'Watch Together · '").waitForExistence(timeout: 20))
        guard let id = joinAsGuest(movieId: shots.movieId, server: demo.server, token: shots.guestToken) else { return }
        defer { endTogether(id, server: demo.server, token: shots.guestToken) }
        XCTAssertTrue(element(app, "label == 'Watch Together · 2 here'").waitForExistence(timeout: 20))
        XCTAssertTrue(element(app, "label CONTAINS %@", shots.guest).exists, "the lobby does not show the guest")
        Thread.sleep(forTimeInterval: 2)
        capture("07-watch-together")
    }

    func nowPlaying(_ shots: ShotConfiguration) {
        if pad {
            nav("Music")
            // The Albums grid lists it; the hidden sidebar leaves XCTest calling the chips unhittable.
            let album = element(app, "label BEGINSWITH %@", shots.album)
            XCTAssertTrue(album.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 3)
            tap(album, "album")
            if !element(app, "label BEGINSWITH %@", shots.song).waitForExistence(timeout: 8) { tap(album, "album") }
        } else {
            tap(app.tabBars.buttons["Music"], "Music")
            tap(button("Artists"), "Artists")
            tap(element(app, "label BEGINSWITH %@", shots.artist), "artist")
            tap(element(app, "label BEGINSWITH %@", shots.album), "album")
        }
        tap(element(app, "label BEGINSWITH %@ AND NOT (label BEGINSWITH 'Now playing')", shots.song), "song")
        Thread.sleep(forTimeInterval: 3)
        if !element(app, "label == 'Playing from'").exists {
            tap(element(app, "label BEGINSWITH 'Now playing: '"), "mini player")
        }
        XCTAssertTrue(element(app, "label == 'Playing from'").waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3)
        capture("04-now-playing", settle: false)
        tap(button("Stop"), "Stop")
    }

    // MARK: Driving

    func capture(_ name: String, settle: Bool = true) {
        Thread.sleep(forTimeInterval: 1)
        clearAlerts()
        captureStoreImage(name, of: app, in: app, settle: settle)
    }

    /// The local network prompt and the password manager's offer, which may come at any time. A tap on one
    /// that has just gone fails the test, and an expected failure would end it, so each is tapped only while
    /// hittable.
    func clearAlerts() {
        let decline = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
            .descendants(matching: .any)["Not Now"].firstMatch
        if decline.exists, decline.isHittable { decline.tap() }
        for label in ["Allow", "Don’t Allow", "Don’t Allow", "OK"] {
            let alert = springboard.alerts.buttons[label]
            if alert.exists, alert.isHittable {
                alert.tap()
                return
            }
        }
    }

    func tap(_ target: XCUIElement, _ what: String) {
        guard target.waitForExistence(timeout: 20) else { return XCTFail("missing " + what) }
        let deadline = Date().addingTimeInterval(15)
        while !target.isHittable, Date() < deadline {
            clearAlerts()
            Thread.sleep(forTimeInterval: 0.3)
        }
        if target.isHittable {
            target.tap()
        } else {
            target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// The movie by Home's Continue Watching, which features it. A deep link would put "Safari" in the
    /// iPad's status bar, or open a second window.
    func fromHome(_ action: String) {
        home()
        // The Home tab keeps the page it last showed.
        let back = app.buttons["BackButton"].firstMatch
        for _ in 0..<3 where back.exists { tap(back, "Back") }
        tap(button(action), "Continue Watching " + action)
        Thread.sleep(forTimeInterval: 2)
    }

    /// The player's controls, which hide while it plays.
    func reveal() {
        if !element(app, "label == 'Seek'").exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        }
    }

    /// A sidebar row, or the floating tab bar's button when the sidebar is hidden.
    func nav(_ name: String) {
        let cell = app.cells[name].firstMatch
        let fromSidebar = cell.exists
        tap(fromSidebar ? cell : button(name), name)
        // In portrait the sidebar overlays the page until hidden.
        let hide = button("Hide Sidebar")
        if fromSidebar, hide.waitForExistence(timeout: 2) {
            hide.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    func home() {
        if pad { nav("Home") } else { tap(app.tabBars.buttons["Home"], "Home") }
    }

    /// Signs in when the app holds no session, leaving Who's watching; otherwise leaves it as it launched.
    func signIn(_ demo: DemoConfiguration) {
        let server = app.textFields["Server"]
        let deadline = Date().addingTimeInterval(30)
        while !server.exists, !app.buttons[demo.profile].exists, !element(app, "label BEGINSWITH 'Profile: '").exists,
            Date() < deadline
        {
            clearAlerts()
            Thread.sleep(forTimeInterval: 0.25)
        }
        guard server.exists else { return }
        server.tap()
        // A signed-out app keeps its last server, and the tap leaves the cursor inside it.
        if let kept = server.value as? String, !kept.isEmpty, kept != server.placeholderValue {
            server.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
            server.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: kept.count))
        }
        server.typeText(demo.server)
        app.textFields["Email"].tap()
        _ = element(app, "label BEGINSWITH 'Checking'").waitForNonExistence(timeout: 30)
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(demo.email)
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText(demo.password + "\n")
        XCTAssertTrue(app.buttons[demo.profile].waitForExistence(timeout: 30))
        // The password manager's offer comes a moment after.
        let settle = Date().addingTimeInterval(8)
        while Date() < settle {
            clearAlerts()
            Thread.sleep(forTimeInterval: 0.5)
        }
        // The offer leaves a "◀ Safari" breadcrumb in the status bar until the app relaunches.
        app.terminate()
        app.launch()
    }

    func chooseProfile(_ name: String) {
        let profile = app.buttons[name]
        guard profile.exists else { return }
        tap(profile, "profile")
        let browsing = element(app, "label BEGINSWITH 'Profile: '")
        XCTAssertTrue(browsing.waitForExistence(timeout: 40), "the profile did not open")
    }
}
