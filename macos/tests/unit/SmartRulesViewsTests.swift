import AppKit
import RabbitEarsAPI
import SwiftUI
import Vision
import XCTest

@testable import RabbitEarsKit

/// The name and rules sheets and a smart playlist's page, drawn offscreen and read back as the text they show.
@MainActor
final class SmartRulesViewsTests: XCTestCase {
    private var synced: SyncedReplica!
    private var window: NSWindow?

    override func setUp() async throws {
        synced = try SyncedReplica { db in
            try db.account(1, "Avery")
            try db.playlist(4, "Movie night")
        }
    }

    override func tearDown() async throws {
        window?.close()
        synced.remove()
    }

    func testTheSheetShowsEachRowAndTheOwnersNoteOnlyForAPersonalField() async throws {
        let editor = SmartRulesEditor(
            target: .newPlaylist(name: "Late ones", kind: .movies), client: synced.client, queue: synced.queue,
            profileId: 1)
        editor.groups[0].conditions[0].op = .contains
        editor.addCondition(to: editor.groups[0].id)
        editor.groups[0].conditions[1].field = .runtime
        editor.groups[0].conditions[1].op = .ge
        try await show(SmartRulesSheet(editor: editor))
        let text = try await shown()
        for expected in [
            "New smart playlist", "Match", "of these conditions", "Title", "contains", "Runtime",
            "at least", "min", "+ Condition", "+ Group", "Order by", "the usual order", "Keep the first", "titles",
            "Cancel",
            "Save",
        ] {
            // Recognition reads a control's glyph beside its text, as "min -".
            XCTAssertTrue(text.contains { $0.contains(expected) }, "\(expected) in \(text)")
        }
        XCTAssertFalse(text.contains { $0.contains("owner") }, "\(text)")
        XCTAssertFalse(text.contains("of:"), "one group reads as its conditions")
        XCTAssertFalse(text.contains("Name") || text.contains("Movies"), "the name sheet asked both: \(text)")

        editor.groups[0].conditions[1].field = .watched
        try await settle()
        let personal = try await shown()
        XCTAssertTrue(personal.contains { $0.hasPrefix("Yes") }, "\(personal)")
        XCTAssertTrue(personal.contains { $0.contains("the owner’s") }, "\(personal)")

        editor.addGroup()
        try await settle()
        let grouped = try await shown()
        XCTAssertTrue(grouped.contains("of these groups"), "\(grouped)")
        XCTAssertTrue(grouped.contains("of:"), "\(grouped)")
    }

    func testAStationsSheetNamesNoName() async throws {
        let station: Station = Fixtures.decode(Fixtures.station(5, "Late show", kind: "tv"))
        let rules = SmartRulesEditor(
            target: .station(station), client: synced.client, queue: synced.queue, profileId: 1)
        try await show(SmartRulesSheet(editor: rules))
        let stationText = try await shown()
        XCTAssertTrue(stationText.contains("Station rules"), "\(stationText)")
        XCTAssertFalse(stationText.contains("Name"), "\(stationText)")
    }

    func testANewListsNameSheetOffersSmartOffByDefaultAndARenameDoesNot() async throws {
        let app = try await signedIn()
        let playlists = synced.playlists()
        try await show(
            PlaylistNameSheet(request: PlaylistNameRequest(kind: .tv)).environment(playlists).environment(Browser())
                .environment(app))
        let text = try await shown()
        for expected in ["New playlist", "Smart", "Fills itself from rules you set.", "Create"] {
            XCTAssertTrue(text.contains(expected), "\(expected) in \(text)")
        }

        await playlists.load()
        let renaming = PlaylistNameRequest(renaming: try XCTUnwrap(playlists.playlists.first))
        try await show(
            PlaylistNameSheet(request: renaming).environment(playlists).environment(Browser()).environment(app))
        let rename = try await shown()
        XCTAssertTrue(rename.contains("Rename playlist"), "\(rename)")
        XCTAssertFalse(rename.contains("Smart"), "\(rename)")
    }

    func testCreateWithSmartOnHandsTheNameAndKindToTheRuleEditor() throws {
        let request = PlaylistNameRequest(kind: .tv)
        XCTAssertNil(request.smartRules(named: "Late ones", smart: false), "off makes the playlist at once")
        let playlist = try XCTUnwrap(request.smartRules(named: "Late ones", smart: true))
        guard case .newPlaylist(let name, let kind) = playlist.target else { return XCTFail("a new playlist’s rules") }
        XCTAssertEqual(name, "Late ones")
        XCTAssertEqual(kind, .tv)
        XCTAssertNil(PlaylistNameRequest(kind: .tv, itemId: UID.n(9)).smartRules(named: "x", smart: true))
        XCTAssertNil(request.smartRules(named: "  ", smart: true), "Return in a blank name goes nowhere")
    }

    /// The sparkle is a symbol, which Vision does not read as text, so it is
    /// found as marks drawn on the app's ground beside the name.
    func testASmartPlaylistsBadgeIsTheSparkleAlone() async throws {
        let plain = try await playlistPage(smart: false)
        let smart = try await playlistPage(smart: true)
        XCTAssertEqual(plain.marks, 0, "a plain playlist has nothing beside its name: \(plain.text)")
        XCTAssertGreaterThan(smart.marks, 0, "a smart playlist has the sparkle beside its name: \(smart.text)")
        XCTAssertFalse(smart.text.contains { $0.contains("Smart") }, "the badge shows no word: \(smart.text)")
    }

    // MARK: Drawing and reading back

    /// Playlist 4's page on the app's ground: the text it shows and the pixels
    /// beside its name that differ from that ground.
    private func playlistPage(smart: Bool) async throws -> (text: [String], marks: Int) {
        let playlists = synced.playlists()
        await playlists.load()
        playlists.playlists = playlists.playlists.map { playlist in
            var playlist = playlist
            playlist.smart = smart
            return playlist
        }
        let app = try await signedIn()
        let catalog = CatalogModel(client: synced.client, replica: synced.replica, profileId: 1)
        let page = PlaylistScreen(id: 4).environment(playlists).environment(catalog).environment(Browser())
            .environment(app)
        try await show(page.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.ground))
        try await TextRecognition.require()
        let view = try XCTUnwrap(window?.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let lines = try await request.perform(on: try XCTUnwrap(bitmap.cgImage)).compactMap { line in
            line.topCandidates(1).first.map { (text: $0.string, box: line.boundingBox) }
        }
        let name = try XCTUnwrap(lines.first { $0.text.hasPrefix("Movie night") }, "\(lines.map(\.text))")
        let size = CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        let row = name.box.toImageCoordinates(size, origin: .upperLeft)
        let ground = try XCTUnwrap(NSColor(Theme.ground).usingColorSpace(.sRGB))
        var marks = 0
        for column in Int(row.maxX) + 8..<min(bitmap.pixelsWide, Int(row.maxX) + 60) {
            for line in Int(row.minY)..<Int(row.maxY) {
                guard let pixel = bitmap.colorAt(x: column, y: line)?.usingColorSpace(.sRGB) else { continue }
                let distance =
                    abs(pixel.redComponent - ground.redComponent) + abs(pixel.greenComponent - ground.greenComponent)
                    + abs(pixel.blueComponent - ground.blueComponent)
                if distance > 0.1 { marks += 1 }
            }
        }
        return (lines.map(\.text), marks)
    }

    private func signedIn() async throws -> AppModel {
        let transport = RoutingTransport([
            "POST /auth/sign-in": (.created, #"{"token":"tok-1","me":\#(Fixtures.me)}"#), "GET /me": (.ok, Fixtures.me),
        ])
        let app = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport,
            replicaDirectory: Fixtures.replicas)
        try await app.signIn(server: "127.0.0.1", email: "a@example.test", password: "x")
        return app
    }

    private func show(_ view: some View) async throws {
        window?.close()
        let controller = NSHostingController(rootView: AnyView(view))
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(.init(width: 900, height: 700))
        self.window = window
        try await settle()
    }

    private func shown() async throws -> [String] {
        try await TextRecognition.require()
        let view = try XCTUnwrap(window?.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let observations = try await request.perform(on: try XCTUnwrap(bitmap.cgImage))
        // Recognition reads an ellipsis as three periods and an apostrophe as a straight one.
        return observations.compactMap {
            $0.topCandidates(1).first?.string.replacingOccurrences(of: "...", with: "…")
                .replacingOccurrences(of: "'", with: "’")
        }
    }

    private func settle() async throws { try await Task.sleep(for: .seconds(1)) }
}
