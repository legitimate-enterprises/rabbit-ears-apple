import AppKit
import GRDB
import RabbitEarsAPI
import SwiftUI
import Vision
import XCTest

@testable import RabbitEarsKit

/// The Now Playing page, drawn offscreen and read back.
@MainActor
final class NowPlayingControlsTests: XCTestCase {
    func testShuffleAndRepeatAreIconsWithNoText() async throws {
        try await TextRecognition.require()
        let transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
            "POST /profiles/\(UID.n(1))/unlock": (.noContent, ""),
            "POST /playback/sessions": (.created, Fixtures.audioStream(1)),
        ])
        let model = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport,
            replicaDirectory: Fixtures.replicas)
        try await model.signIn(server: "127.0.0.1", email: "a@example.test", password: "x")
        try await model.choose(model.profiles[0])
        let fixture = ReplicaFixture()
        defer { fixture.remove() }
        try XCTUnwrap(model.sync).replica.adopt(
            fixture.v1File { db in
                try db.account(1, "Avery")
                try db.artist(40, "Radiohead")
                try db.album(50, "In Rainbows", artist: 40, year: 2007)
                try db.song(1, "15 Step", album: 50, track: 1)
            })
        let browser = Browser()
        var player: MusicPlayer?
        let controller = NSHostingController(
            rootView: MainView(
                nowPlaying: SystemNowPlayingCenter { _ in nil }, entered: { player = $0 }, browser: browser
            )
            .environment(model).environment(MainWindowState()))
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 1200, height: 760),
            styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(.init(width: 1200, height: 760))
        defer { window.close() }
        try await settle()
        browser.open(.album(50))
        try await settle()
        let detail = try await XCTUnwrap(model.musicModel).album(50)
        try await XCTUnwrap(player).play(detail.songs, source: detail.album.title)
        browser.open(.nowPlaying)
        try await settle()

        let view = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let lines = try await request.perform(on: try XCTUnwrap(bitmap.cgImage))
            .compactMap { $0.topCandidates(1).first?.string }
        XCTAssertTrue(lines.contains { $0.contains("15 Step") }, "the Now Playing page is showing: \(lines)")
        for word in ["Shuffle", "Repeat", "Stop"] {
            XCTAssertFalse(lines.contains { $0.contains(word) }, "\(word) is an icon, not text: \(lines)")
        }
    }

    private func settle() async throws { try await Task.sleep(for: .seconds(1)) }
}
