import XCTest

@MainActor
extension XCTestCase {
    /// From a launch, the demo profiles: signing in first while the app holds no session, as on a new simulator.
    func showProfiles(_ app: XCUIApplication, _ demo: DemoConfiguration) {
        let address = app.buttons["Enter an address"]
        let profile = app.buttons[demo.profile]
        let deadline = Date().addingTimeInterval(30)
        while !address.exists, !profile.exists, Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        if address.exists {
            select(address, in: app)
            let server = app.textFields["Server address"]
            XCTAssertTrue(server.waitForExistence(timeout: 10))
            select(server, in: app)
            // A signed-out app keeps its last server.
            if let kept = server.value as? String, !kept.isEmpty, kept != server.placeholderValue {
                server.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: kept.count))
            }
            server.typeText(demo.server + "\n")
            // The demo server answers TLS with its own key, so no warning comes before the code.
            select(app.buttons["Sign in with a password instead"], in: app)
            enter(demo.email, into: app.textFields["Email"], in: app)
            enter(demo.password, into: app.secureTextFields["Password"], in: app)
            select(app.buttons["Sign in"], in: app)
        }
        XCTAssertTrue(profile.waitForExistence(timeout: 20))
    }

    func enter(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
        select(field, in: app)
        field.typeText(text)
        XCUIRemote.shared.press(.menu)
    }

    /// The control with focus, once focus has landed after a screen or the keyboard changes.
    func focused(in app: XCUIApplication) -> XCUIElement {
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 5), "No focused control")
        return focused
    }

    /// Focus movement uses the real remote and fails if the target cannot be reached.
    func select(_ target: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(target.waitForExistence(timeout: 15))
        for _ in 0..<30 {
            if target.hasFocus {
                XCUIRemote.shared.press(.select)
                return
            }
            let destination = target.frame
            let origin = focused(in: app).frame
            let direction: XCUIRemote.Button
            if destination.minY >= origin.maxY {
                direction = .down
            } else if destination.maxY <= origin.minY {
                direction = .up
            } else {
                direction = destination.midX > origin.midX ? .right : .left
            }
            XCUIRemote.shared.press(direction)
        }
        XCTFail("Could not focus " + target.label)
    }
}
