import XCTest

/// The local demo server supplies public, disposable identities and a known movie.
struct DemoConfiguration {
    let server: String
    let email: String
    let password: String
    let profile: String
    let movie: String

    init() throws {
        let environment = ProcessInfo.processInfo.environment
        func required(_ key: String) throws -> String {
            guard let value = environment["RABBIT_EARS_UI_" + key], !value.isEmpty else {
                throw NSError(
                    domain: "DemoConfiguration", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Run make test-ui or make screenshots; missing " + key])
            }
            return value
        }
        server = try required("SERVER")
        email = try required("EMAIL")
        password = try required("PASSWORD")
        profile = try required("PROFILE")
        movie = try required("MOVIE")
    }
}

@MainActor
extension XCTestCase {
    /// Store exports include only these named attachments, never failure diagnostics.
    func captureStoreImage(_ name: String, app: XCUIApplication) {
        guard ProcessInfo.processInfo.environment["RABBIT_EARS_UI_SCREENSHOTS"] == "1" else { return }
        guard let settled = settledScreenshot(app) else { return XCTFail("The screenshot did not settle: " + name) }
        let attachment = XCTAttachment(screenshot: settled)
        attachment.name = "store-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The page once local artwork, which loads asynchronously, has rendered and it stops changing; nil if it
    /// never settles.
    func settledScreenshot(_ app: XCUIApplication) -> XCUIScreenshot? {
        var previous = app.screenshot()
        var stable = 0
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            let current = app.screenshot()
            stable = current.pngRepresentation == previous.pngRepresentation ? stable + 1 : 0
            previous = current
            if stable >= 4 { return current }
        }
        return nil
    }

    func assertPlaybackStarted(in app: XCUIApplication) {
        // The label exists before the player knows its mode, so the wait is for the mode.
        let quality = app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format: "label MATCHES %@", "Playback quality: .*(Direct play|Remux|Audio transcode|Transcode).*")
            ).firstMatch
        XCTAssertTrue(quality.waitForExistence(timeout: 30), "no playback mode was shown")
        let seek = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Seek'")).firstMatch
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if !seek.exists {
                #if os(tvOS)
                    XCUIRemote.shared.press(.down)
                #else
                    app.tap()
                #endif
            }
            if seek.exists, let value = seek.value as? String {
                let parts = value.split(separator: ":").compactMap { Double($0) }
                if parts.count >= 2, parts.reduce(0, { $0 * 60 + $1 }) > 0 { return }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("Playback must advance beyond zero; a quality label alone is insufficient.")
    }
}
