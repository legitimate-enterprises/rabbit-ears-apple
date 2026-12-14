import XCTest

/// The App Store set on an Apple TV, signed in to the demo server. `make screenshots` runs it.
@MainActor
final class StoreScreenshots: XCTestCase {
    lazy var app = XCUIApplication()

    func testStoreSet() throws {
        let demo = try DemoConfiguration()
        let shots = try ShotConfiguration()
        app.launch()
        showProfiles(app, demo)
        for name in [demo.profile, shots.guest, "Ivy", "Leo"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 10), "Who's watching lacks " + name)
        }
        if shots.wants("05") { capture("05-whos-watching") }
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))
        XCTAssertTrue(app.staticTexts[demo.movie].firstMatch.waitForExistence(timeout: 20))
        if shots.wants("01") {
            XCTAssertTrue(element(app, "label CONTAINS ' left'").waitForExistence(timeout: 10), "no time left")
            Thread.sleep(forTimeInterval: 3)
            capture("01-home")
        }
        if shots.wants("02") || shots.wants("03") || shots.wants("07") { details(demo, shots) }
        if shots.wants("06") {
            tab("section-movies")
            pick("Stations")
            XCTAssertTrue(element(app, "label CONTAINS 'On now'").waitForExistence(timeout: 20), "no station on now")
            Thread.sleep(forTimeInterval: 3)
            capture("06-stations")
        }
        if shots.wants("04") { nowPlaying(shots) }
    }

    func details(_ demo: DemoConfiguration, _ shots: ShotConfiguration) {
        open("item", shots.movieId)
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 2)
        if shots.wants("02") { capture("02-movie-details") }

        if shots.wants("07") {
            select(app.buttons["More"], in: app)
            Thread.sleep(forTimeInterval: 1.5)
            pick("Watch Together")
            XCTAssertTrue(element(app, "label BEGINSWITH 'Watch Together'").waitForExistence(timeout: 15))
            if let id = joinAsGuest(movieId: shots.movieId, server: demo.server, token: shots.guestToken) {
                XCTAssertTrue(app.staticTexts["Watch Together · 2 here"].waitForExistence(timeout: 20))
                XCTAssertTrue(element(app, "label CONTAINS %@", shots.guest).exists, "the lobby lacks the guest")
                Thread.sleep(forTimeInterval: 2)
                capture("07-watch-together")
                endTogether(id, server: demo.server, token: shots.guestToken)
                Thread.sleep(forTimeInterval: 4)
            }
        }

        if shots.wants("03") {
            select(play, in: app)
            assertPlaybackStarted(in: app)
            XCUIRemote.shared.press(.playPause)
            Thread.sleep(forTimeInterval: 2)
            let seek = element(app, "label == 'Seek'")
            if !seek.exists { XCUIRemote.shared.press(.down) }
            XCTAssertTrue(seek.waitForExistence(timeout: 5))
            XCTAssertTrue((seek.value as? String)?.hasPrefix("2:") == true, "not near 2:48: \(seek.value ?? "")")
            Thread.sleep(forTimeInterval: 2)
            capture("03-player", settle: false)
            press(.menu)
        }
    }

    func nowPlaying(_ shots: ShotConfiguration) {
        tab("section-music")
        pick(shots.album)
        select(app.buttons["Play"], in: app)
        Thread.sleep(forTimeInterval: 3)
        select(element(app, "label BEGINSWITH 'Now playing:'"), in: app)
        XCTAssertTrue(app.staticTexts[shots.song].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 5)
        capture("04-now-playing", settle: false)
        XCUIRemote.shared.press(.playPause)
    }

    // MARK: Driving

    func capture(_ name: String, settle: Bool = true) {
        Thread.sleep(forTimeInterval: 1)
        captureStoreImage(name, of: app, in: app, settle: settle)
    }

    func open(_ route: String, _ id: String) {
        XCUIDevice.shared.system.open(URL(string: "rabbit-ears://\(route)/\(id)")!)
        Thread.sleep(forTimeInterval: 3)
    }

    func press(_ button: XCUIRemote.Button, _ times: Int = 1) {
        for _ in 0..<times {
            XCUIRemote.shared.press(button)
            Thread.sleep(forTimeInterval: 1)
        }
    }

    /// Back out to the tab bar, then onto the tab.
    func tab(_ id: String) {
        let target = app.buttons[id]
        let onBar = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'section-' AND hasFocus == true"))
            .firstMatch
        for _ in 0..<6 where !(target.exists && target.isHittable) { press(.menu) }
        for _ in 0..<8 where !onBar.exists { press(.up) }
        select(target, in: app)
        Thread.sleep(forTimeInterval: 2)
    }

    func pick(_ text: String) {
        let target = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label CONTAINS %@", text, text))
            .firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 15), "missing " + text)
        select(target, in: app)
        Thread.sleep(forTimeInterval: 2)
    }
}
