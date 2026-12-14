import AppKit
import RabbitEarsAPI
import SwiftUI
import Vision
import XCTest

@testable import RabbitEarsKit

/// Who's watching and Preferences, drawn offscreen and read back as the text they show.
@MainActor
final class ProfileViewsTests: XCTestCase {
    private var transport: RoutingTransport!
    private var model: AppModel!
    private var window: NSWindow?
    /// Removed in tearDown: XCTest reports the error a `defer` swallows in place of one thrown past it.
    private var fixture: ReplicaFixture?

    override func setUp() async throws {
        let admin = Fixtures.adult.replacingOccurrences(of: #""isAdmin":false"#, with: #""isAdmin":true"#)
        let me = Fixtures.me.replacingOccurrences(of: Fixtures.adult, with: admin)
        transport = RoutingTransport([
            "POST /auth/sign-in": (.created, #"{"token":"tok-1","me":\#(me)}"#),
            "GET /me": (.ok, me),
            "POST /me/lock": (.noContent, ""),
            "POST /profiles/\(UID.n(1))/unlock": (.noContent, ""),
            "POST /profiles/\(UID.n(2))/unlock": (.noContent, ""),
        ])
        let downloads = DownloadStore(directory: Fixtures.replicas, downloader: FakeDownloader(), facts: { .decoder })
        model = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport, downloads: downloads,
            replicaDirectory: Fixtures.replicas)
        try await model.signIn(server: "127.0.0.1", email: "a@example.test", password: "x")
    }

    override func tearDown() async throws {
        window?.close()
        fixture?.remove()
        fixture = nil
    }

    func testWhoIsWatchingOnlyPicksAProfileEvenForTheOwner() async throws {
        XCTAssertTrue(model.setsOwnPin)
        try await show(WhosWatchingView(), height: 600)
        let text = try await shown().map(\.text)
        XCTAssertTrue(text.contains("Avery"), "\(text)")
        XCTAssertTrue(text.contains("Robin"), "\(text)")
        XCTAssertFalse(text.contains { $0.contains("Add") }, "\(text)")
    }

    func testPreferencesListTheirSectionsBesideBrowsing() async throws {
        try await model.choose(model.profiles[0])
        try await show(PreferencesView(), height: 900)
        let text = try await shown().map(\.text)
        for expected in [
            "Avery", "Browsing", "Playback", "Downloads", "This Mac", "Household", "Account", "Troubleshooting", "Home",
            "Next Up", "Recently added",
        ] {
            XCTAssertTrue(text.contains(expected), "\(expected) in \(text)")
        }
        for gone in [
            "Done", "Save", "Cancel", "Continue Watching", "Autoplay", "Play downloads", "Password…",
            "on every device",
        ] {
            XCTAssertFalse(text.contains(gone), "\(gone) in \(text)")
        }
    }

    func testEachPaneHoldsItsOwnSettings() async throws {
        try await model.choose(model.profiles[0])
        let panes: [(PreferencesPane, [String])] = [
            (.playback, ["Autoplay", "Skip forward", "Skip back", "10 seconds"]),
            (.downloads, ["For Avery", "Play downloads", "On this Mac, for every profile", "Wi-Fi only", "Space"]),
            (.thisMac, ["Remember profile"]),
            (.household, ["Name", "Rename", "Adults", "Kids", "Robin"]),
            (.account, ["Password…", "PIN…", "Admin", "Delete account…"]),
            (.whatsNew, ["Nothing here yet."]),
        ]
        for (pane, expected) in panes {
            try await show(PreferencesView(pane: pane), height: 900)
            let text = try await everything()
            for line in expected { XCTAssertTrue(text.contains(line), "\(line) in \(pane): \(text)") }
            for gone in ["Next Up", "Add a kid…", "Leave this household…"] {
                XCTAssertFalse(text.contains(gone), "\(gone) in \(pane): \(text)")
            }
            window?.close()
        }
    }

    func testFriendsIsAPaneListingRequestsThenFriends() async throws {
        try await model.choose(model.profiles[0])
        let fixture = ReplicaFixture()
        self.fixture = fixture
        try XCTUnwrap(model.sync).replica.adopt(
            fixture.v1File { db in
                try db.account(1, "Avery")
                try db.friend(10, "Bea")
                try db.friend(11, "Cal")
                try db.friendship(1, 10)
                try db.requestIn(40, from: 11, to: 1, created: "2026-03-01T00:00:00Z")
                try db.sees(1, 10, 11)
            })
        try await show(PreferencesView(pane: .friends), height: 900)
        let lines = try await shown()
        let text = lines.map(\.text)
        for expected in ["Friends", "Add Friend…", "Requests", "Cal", "Accept", "Bea"] {
            XCTAssertTrue(text.contains(expected), "\(expected) in \(text)")
        }
        XCTAssertFalse(text.contains("Done"), "a pane, not a sheet: \(text)")
        func top(_ line: String) throws -> CGFloat { try XCTUnwrap(lines.first { $0.text == line }).center.y }
        // In the section list, Friends sits between This Mac and Account.
        XCTAssertGreaterThan(try top("Account"), try top("This Mac"))
        XCTAssertGreaterThan(try top("Cal"), try top("Requests"), "requests first")
        XCTAssertGreaterThan(try top("Bea"), try top("Cal"), "then friends")
    }

    func testHouseholdListsOffersReceivedAndSentAndSharesAProfile() async throws {
        try await model.choose(model.profiles[0])
        let fixture = ReplicaFixture()
        self.fixture = fixture
        try XCTUnwrap(model.sync).replica.adopt(
            fixture.v1File { db in
                try db.account(1, "Avery")
                try db.member(2, "Robin", kind: "kid")
                try db.friend(11, "Cal")
                try db.friend(20, "Pip")
                try db.offerIn(60, of: 20, from: 11, to: 1, created: "2026-03-01T00:00:00Z")
                try db.sees(1, 2, 11, 20)
                try db.offerOut(70, of: 2, from: 1, "pat@example.test", created: "2026-03-01T00:00:00Z")
            })
        try await show(PreferencesView(pane: .household), height: 900)
        let lines = try await shown()
        let text = lines.map(\.text)
        for expected in [
            "Pending offers", "Pip", "Cal offers to share Pip with your household", "Decline", "Accept",
            "Offers Sent (1)", "Share a Profile",
        ] {
            // Recognition reads an ellipsis or a disclosure chevron as extra marks.
            XCTAssertTrue(text.contains { $0.contains(expected) }, "\(expected) in \(text)")
        }
        func top(_ line: String) throws -> CGFloat { try XCTUnwrap(lines.first { $0.text.contains(line) }).center.y }
        XCTAssertGreaterThan(try top("Offers Sent (1)"), try top("Pip"), "received first, sent last")
        // Recognition reads the link's icon as a trailing mark.
        XCTAssertTrue(text.contains { $0.hasPrefix("Manage your household on the web") }, "\(text)")
        window?.close()
        try await show(PreferencesView(pane: .friends), height: 900)
        let friends = try await shown().map(\.text)
        for gone in ["Share a Profile", "offers to share", "Offers Sent"] {
            XCTAssertFalse(friends.contains { $0.contains(gone) }, "\(gone) in \(friends)")
        }
    }

    func testOnlyWhatAProfileHasIsListed() {
        XCTAssertEqual(
            PreferencesPane.shown(kid: false, downloads: true, household: true, friends: true),
            [.browsing, .playback, .downloads, .thisMac, .household, .friends, .account, .whatsNew, .troubleshooting])
        XCTAssertEqual(
            PreferencesPane.shown(kid: false, downloads: false, household: false, friends: false),
            [.browsing, .playback, .thisMac, .account, .whatsNew, .troubleshooting])
        XCTAssertEqual(PreferencesPane.shown(kid: true, downloads: true, household: true, friends: true), [.playback])
        XCTAssertEqual(PreferencesPane.thisMac.title, "This Mac")
    }

    func testAKidsPreferencesAreTheirPlaybackAlone() async throws {
        try await model.choose(model.profiles[1], pin: "1234")
        try await show(PreferencesView(), height: 900)
        let text = try await shown().map(\.text)
        for expected in ["Robin", "Playback", "Autoplay", "Skip forward", "Skip back"] {
            XCTAssertTrue(text.contains(expected), "\(expected) in \(text)")
        }
        for gone in ["Browsing", "Downloads", "This Mac", "Account", "Home", "Hide kids’ content", "Troubleshooting"] {
            XCTAssertFalse(text.contains(gone), "\(gone) in \(text)")
        }
        XCTAssertFalse(text.contains { $0.hasPrefix("What") }, "no What’s new: \(text)")
        XCTAssertFalse(
            text.contains { $0.contains("Friend") || $0.contains("request") || $0.contains("Household") }, "\(text)")
    }

    func testAVisitingAdultWhoIsNotAnAdminMayLeaveButSetsNoPinHere() async throws {
        let jo = Fixtures.account(1, "Jo").replacingOccurrences(
            of: #""pending":false"#, with: #""pending":false,"households":2,"present":true"#)
        let visiting = Fixtures.me.replacingOccurrences(of: Fixtures.adult, with: jo)
        transport.routes["GET /me"] = (.ok, visiting)
        await model.reload()
        try await model.choose(model.profiles[0])
        XCTAssertTrue(model.visiting)
        try await show(PreferencesView(pane: .account), height: 900)
        let text = try await shown().map(\.text)
        XCTAssertTrue(text.contains("Leave this household…"), "\(text)")
        XCTAssertFalse(text.contains("PIN…"), "\(text)")
        XCTAssertFalse(text.contains("Admin"), "\(text)")
    }

    func testAPreferenceSavesAsItIsChanged() async throws {
        try await model.choose(model.profiles[0])
        let fixture = ReplicaFixture()
        self.fixture = fixture
        try XCTUnwrap(model.sync).replica.adopt(fixture.v1File { db in try db.account(1, "Avery") })
        try await show(PreferencesView(pane: .playback), height: 900)
        XCTAssertNotEqual(model.activeProfile?.autoplay, false)
        let lines = try await shown()
        let autoplay = try XCTUnwrap(lines.first { $0.text == "Autoplay" }, "\(lines.map(\.text))")
        let view = try XCTUnwrap(window?.contentView)
        func distance(_ control: NSSwitch) -> CGFloat {
            let center = view.convert(NSPoint(x: control.bounds.midX, y: control.bounds.midY), from: control)
            return abs(center.y - autoplay.center.y)
        }
        // Its own switch, the one level with the label.
        let toggle = try XCTUnwrap(switches(in: view).min { distance($0) < distance($1) })
        toggle.performClick(nil)
        try await settle()
        XCTAssertEqual(model.activeProfile?.autoplay, false, "saved with no Save to press")
    }

    func testHomeRowsTakeThePaneHeightAndOtherPanesScroll() async throws {
        try await model.choose(model.profiles[0])
        // The main window's content is at least 600 points tall.
        try await show(PreferencesView(), height: 600)
        let rows = try XCTUnwrap(paneScrollView())
        XCTAssertGreaterThan(rows.frame.height, 300, "Home rows, not squeezed to 150 points")
        window?.close()
        // Shorter than the pane's content, which scrolls rather than squeezing.
        try await show(PreferencesView(pane: .downloads), height: 360)
        let scroll = try XCTUnwrap(paneScrollView())
        XCTAssertGreaterThan(scroll.documentView?.frame.height ?? 0, scroll.contentView.bounds.height)
    }

    func testPreferencesAreForAnyProfileBrowsing() async throws {
        XCTAssertFalse(model.offersPreferences, "at Who’s watching")
        try await model.choose(model.profiles[0])
        XCTAssertTrue(model.offersPreferences)
        await model.switchProfile()
        try await model.choose(model.profiles[1], pin: "1234")
        XCTAssertTrue(model.offersPreferences, "for a kid, their Playback")
        await model.signOut()
        XCTAssertFalse(model.offersPreferences, "signed out")
    }

    func testPreferencesIsAPageOfTheWindowsHistory() {
        let browser = Browser()
        browser.open(.album(.n(5)))
        browser.openPreferences()
        browser.openPreferences()
        XCTAssertEqual(browser.path, [.album(.n(5)), .preferences], "pushed once")
        browser.history.back()
        XCTAssertEqual(browser.path, [.album(.n(5))])
        browser.history.forward()
        XCTAssertEqual(browser.path.last, .preferences)
    }

    func testAPlayerOverTheWindowKeepsPreferencesClosedUntilItIsSetAside() {
        let browser = Browser()
        browser.playing = PlayRequest(item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self))
        browser.openPreferences()
        XCTAssertEqual(browser.path, [])
        browser.pictureInPicture = true
        browser.openPreferences()
        XCTAssertEqual(browser.path, [.preferences])
    }

    func testTheAppMenusPreferencesOpenInTheMainWindow() async throws {
        try await model.choose(model.profiles[0])
        let app = MainWindowState()
        // Asked for with the window closed, as Cmd-, does before it opens the window.
        app.preferencesRequested = true
        try await show(
            MainView(nowPlaying: SystemNowPlayingCenter { _ in nil }).environment(app), height: 760, width: 1200)
        try await settle()
        var text = try await shown().map(\.text)
        XCTAssertTrue(text.contains("This Mac"), "\(text)")
        XCTAssertFalse(app.preferencesRequested, "taken")

        app.preferencesRequested = true
        try await settle()
        text = try await shown().map(\.text)
        XCTAssertTrue(text.contains("This Mac"), "asked again, still there: \(text)")
    }

    // MARK: Drawing and reading back

    private struct Line {
        let text: String
        /// In the hosting view's coordinates.
        let center: CGPoint
    }

    private func show(_ view: some View, height: CGFloat, width: CGFloat = 900) async throws {
        let controller = NSHostingController(rootView: AnyView(view.environment(model)))
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(.init(width: width, height: height))
        self.window = window
        try await settle()
    }

    /// The text of every part of a scrolling view, scrolled through from the top.
    private func everything() async throws -> [String] {
        var text = try await shown().map(\.text)
        if let scroll = paneScrollView(), let document = scroll.documentView {
            var top: CGFloat = 0
            while top + scroll.contentView.bounds.height < document.frame.height {
                top += scroll.contentView.bounds.height / 2
                scroll.contentView.scroll(to: .init(x: 0, y: top))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await settle()
                text += try await shown().map(\.text)
            }
        }
        return text
    }

    private func shown(in shownWindow: NSWindow? = nil) async throws -> [Line] {
        try await TextRecognition.require()
        let view = try XCTUnwrap((shownWindow ?? window)?.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let observations = try await request.perform(on: try XCTUnwrap(bitmap.cgImage))
        return observations.compactMap { observation in
            // Recognition reads an ellipsis as three periods and an apostrophe as a straight one.
            guard
                let text = observation.topCandidates(1).first?.string.replacingOccurrences(of: "...", with: "…")
                    .replacingOccurrences(of: "'", with: "’")
            else { return nil }
            let box = observation.boundingBox.cgRect
            let fromTop = view.isFlipped ? 1 - box.midY : box.midY
            return Line(text: text, center: .init(x: box.midX * view.bounds.width, y: fromTop * view.bounds.height))
        }
    }

    /// The pane's own, right of the section list's.
    private func paneScrollView() -> NSScrollView? {
        guard let content = window?.contentView else { return nil }
        func all(_ view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all)
        }
        return all(content).max {
            content.convert($0.bounds, from: $0).minX < content.convert($1.bounds, from: $1).minX
        }
    }

    private func switches(in view: NSView) -> [NSSwitch] {
        ((view as? NSSwitch).map { [$0] } ?? []) + view.subviews.flatMap(switches)
    }

    private func settle() async throws { try await Task.sleep(for: .seconds(1)) }
}

/// Friends' sheets, drawn as Preferences' panes are.
@MainActor
extension ProfileViewsTests {
    func testSharingAProfileAsksForAnAdultInTheOtherHousehold() async throws {
        try await model.choose(model.profiles[0])
        try await show(ShareProfileView(model: FriendsModel(app: model)), height: 400, width: 400)
        let text = try await shown().map(\.text)
        XCTAssertTrue(text.contains("Email of an adult in the other household"), "\(text)")
    }
}
