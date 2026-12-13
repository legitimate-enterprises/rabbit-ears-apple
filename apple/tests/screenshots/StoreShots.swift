import XCTest

/// What `scripts/screenshots.sh` looked up on the demo server, beside `DemoConfiguration`'s sign-in.
struct ShotConfiguration {
    let movieId: String
    let album: String
    let song: String
    let artist: String
    let guest: String
    let guestToken: String
    let serverName: String
    let only: Set<String>

    init() throws {
        let environment = ProcessInfo.processInfo.environment
        func required(_ key: String) throws -> String {
            guard let value = environment["SHOTS_" + key], !value.isEmpty else {
                throw NSError(
                    domain: "ShotConfiguration", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Run make screenshots; missing SHOTS_" + key])
            }
            return value
        }
        movieId = try required("MOVIE_ID")
        album = try required("ALBUM")
        song = try required("SONG")
        artist = try required("ARTIST")
        guest = try required("GUEST")
        guestToken = try required("GUEST_TOKEN")
        serverName = try required("SERVER_NAME")
        only = Set((environment["SHOTS_ONLY"] ?? "").split(separator: ",").map(String.init))
    }

    /// Whether this run takes the shot named `name` (`01-home`): every one unless SHOTS_ONLY lists some.
    func wants(_ name: String) -> Bool {
        only.isEmpty || only.contains { name.hasPrefix($0) }
    }
}

@MainActor
extension XCTestCase {
    /// Attaches `store-<name>`, which the export publishes, once the page settles and shows nothing a store
    /// image must not. `element` is what is captured: the app, or on a Mac its window.
    func captureStoreImage(_ name: String, of element: XCUIElement, in app: XCUIApplication, settle: Bool = true) {
        assertPresentable(app, name)
        let shot: XCUIScreenshot
        if settle {
            guard let settled = settledScreenshot(element) else {
                return XCTFail("The screenshot did not settle: " + name)
            }
            shot = settled
        } else {
            shot = element.screenshot()
        }
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "store-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// No error message, alert, keyboard or spinner on screen.
    func assertPresentable(_ app: XCUIApplication, _ name: String) {
        let error = element(
            app, "label CONTAINS[c] 'went wrong' OR label BEGINSWITH 'Couldn' OR label BEGINSWITH \"Can't reach\"")
        XCTAssertFalse(error.exists, "\(name) shows an error: \(error.exists ? error.label : "")")
        XCTAssertEqual(app.alerts.count, 0, "\(name) shows an alert")
        XCTAssertEqual(app.activityIndicators.count, 0, "\(name) shows a spinner")
        #if os(iOS)
            XCTAssertEqual(app.keyboards.count, 0, "\(name) shows a keyboard")
        #endif
    }

    /// Any element whose label matches `format`.
    func element(_ app: XCUIApplication, _ format: String, _ arguments: CVarArg...) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format, argumentArray: arguments)).firstMatch
    }

    /// The decoded JSON body of a demo server call made as the guest, who joins Watch Together.
    @discardableResult
    func guestCall(_ method: String, _ path: String, server: String, token: String) -> Any? {
        var request = URLRequest(url: URL(string: server + "/api/v2" + path)!)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        var result: Any?
        let done = expectation(description: method + " " + path)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(status) {
                result = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
            }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 30)
        XCTAssertNotNil(result, method + " " + path + " failed")
        return result
    }

    /// Joins the guest to the Watch Together open on `movieId`; its id, to end it afterwards.
    func joinAsGuest(movieId: String, server: String, token: String) -> String? {
        let page = guestCall("GET", "/watch-together?itemId=" + movieId, server: server, token: token)
        let items = (page as? [String: Any])?["items"] as? [[String: Any]] ?? []
        guard let id = items.first?["id"] as? String else {
            XCTFail("The guest finds no Watch Together on the movie")
            return nil
        }
        guestCall("POST", "/watch-together/\(id)/join", server: server, token: token)
        return id
    }

    func endTogether(_ id: String, server: String, token: String) {
        guestCall("DELETE", "/watch-together/\(id)?scope=everyone", server: server, token: token)
    }
}
