import AppKit
import RabbitEarsAPI
import SwiftUI
import XCTest

@testable import RabbitEarsKit

/// The launch's splash over the main window, drawn offscreen.
@MainActor
final class LaunchSplashTests: XCTestCase {
    private var model: AppModel!
    private var window: NSWindow?
    private var fixture: ReplicaFixture!

    override func setUp() async throws {
        let transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
            "POST /profiles/\(UID.n(1))/unlock": (.noContent, ""),
        ])
        model = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport,
            replicaDirectory: Fixtures.replicas)
        try await model.signIn(server: "127.0.0.1", email: "a@example.test", password: "x")
        try await model.choose(model.profiles[0])
        fixture = ReplicaFixture()
        try XCTUnwrap(model.sync).replica.adopt(
            fixture.v1File { db in
                try db.account(1, "Avery")
                try db.library(1, "movies")
                try db.item(20, "movie", "Dune")
            })
    }

    override func tearDown() async throws {
        window?.close()
        fixture.remove()
    }

    /// Home never loads in a window that is not active, so the splash covers it to the end of the test.
    func testTheSplashTakesTheClicksWhileItCoversTheBrowseWindow() async throws {
        show(active: false)
        for _ in 0..<40 where sidebar() == nil { try await Task.sleep(for: .milliseconds(125)) }
        XCTAssertNotNil(sidebar(), "browsing was never made beneath the splash")
        XCTAssertTrue(model.launching.covering)
        XCTAssertFalse(sidebarTakesClicks())
        XCTAssertNotNil(find(LaunchSpinner.Arc.self))
    }

    /// Well inside `LaunchPace.patience`, so only Home's hand-off lifts it in time.
    func testTheSplashLiftsOnceHomeHasLoadedThenLeavesTheWindow() async throws {
        show(active: true)
        for _ in 0..<500 where model.launching.covering { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(model.launching.covering, "Home never handed off")
        // A few frames for the window to take the lift, well inside the fade.
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(sidebarTakesClicks(), "the fading splash takes the click meant for the sidebar")
        try await Task.sleep(for: .seconds(LaunchPace.fadeOut + 0.5))
        XCTAssertNil(find(LaunchSpinner.Arc.self), "the splash is still in the window")
    }

    private func show(active: Bool) {
        let controller = NSHostingController(
            rootView: AnyView(
                RootView(nowPlaying: SystemNowPlayingCenter { _ in nil })
                    .environment(MainWindowState()).environment(model)
                    // An offscreen window is otherwise never active, and Home loads only in one that is.
                    .environment(\.scenePhase, active ? .active : .background)))
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 1200, height: 760),
            styleMask: [.titled, .resizable, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(.init(width: 1200, height: 760))
        self.window = window
    }

    private func sidebar() -> NSTableView? { find(NSTableView.self) }

    private func sidebarTakesClicks() -> Bool {
        guard let content = window?.contentView, let table = sidebar() else { return false }
        let point = table.convert(NSPoint(x: table.bounds.midX, y: table.bounds.minY + 12), to: content.superview)
        var hit = content.hitTest(point)
        while let view = hit, view !== table { hit = view.superview }
        return hit === table
    }

    private func find<View: NSView>(_ type: View.Type) -> View? {
        func search(_ view: NSView) -> View? { (view as? View) ?? view.subviews.lazy.compactMap(search).first }
        return window?.contentView.flatMap(search)
    }
}
