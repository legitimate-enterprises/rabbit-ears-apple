import AppKit
import RabbitEarsAPI
import SwiftUI
import XCTest

@testable import RabbitEarsKit

/// What plays while picture in picture has set the player aside.
@MainActor
final class PlayerAsideTests: XCTestCase {
    func testAPlayerSetAsideGivesTheWindowBackItsNavigation() {
        let browser = Browser()
        browser.playing = PlayRequest(item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self))
        XCTAssertTrue(browser.playerShown)
        browser.pictureInPicture = true
        XCTAssertFalse(browser.playerShown)
    }

    func testWhatStartsReplacesThePlayerSetAside() {
        let browser = Browser()
        browser.playing = PlayRequest(item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self))
        browser.pictureInPicture = true
        browser.tuning = Fixtures.decode(Fixtures.bigScreen, as: Station.self)
        XCTAssertNil(browser.playing)
        let pilot = Fixtures.decode(Fixtures.item(21, "episode", "Pilot"), as: Item.self)
        browser.playing = PlayRequest(item: pilot)
        XCTAssertNil(browser.tuning)
        XCTAssertEqual(browser.playing?.item.id, pilot.id)
    }
}

/// The kit's picture in picture host, which both Apple clients' players sit in, in a real window.
@MainActor
final class PictureInPictureHostTests: XCTestCase {
    @Observable
    final class Stage {
        var identity = 0
        var aside = false
        var music = false
    }

    struct Players: View {
        @Bindable var stage: Stage
        let seen: (PictureInPicture) -> Void

        var body: some View {
            PictureInPictureHost(aside: $stage.aside, musicPlaying: stage.music) { pip in
                Color.clear.onAppear { seen(pip) }.id(stage.identity)
            }
        }
    }

    func testTheWindowOutlivesTheTitlesOfARequestAndClosesForMusic() async throws {
        let stage = Stage()
        var seen: [PictureInPicture] = []
        let controller = NSHostingController(rootView: Players(stage: stage) { seen.append($0) })
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer { window.close() }
        try await settle()
        let pip = try XCTUnwrap(seen.first)
        var closes = 0
        pip.close = { closes += 1 }
        pip.manual = true
        pip.started()
        try await settle()
        XCTAssertTrue(stage.aside)

        var restored: [Bool] = []
        pip.restore { restored.append($0) }
        XCTAssertEqual(restored, [], "AVKit waits until the player shows")
        try await settle()
        XCTAssertEqual(restored, [true])
        XCTAssertFalse(stage.aside)
        pip.stopped()

        pip.manual = true
        pip.started()
        stage.identity = 1
        try await settle()
        XCTAssertEqual(seen.count, 2, "Autoplay's next title")
        XCTAssertTrue(seen.last === pip)
        XCTAssertTrue(stage.aside)

        stage.music = true
        try await settle()
        pip.stopped()
        XCTAssertEqual(closes, 1)
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }
}
