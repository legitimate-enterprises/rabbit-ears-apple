import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension DownloadStoreTests {
    func testEachLibrarysQualityDefaultsByItsKindUntilSet() {
        var settings = DownloadSettings()
        XCTAssertEqual(settings.quality(library: 1, kind: .movie), ._1080p)
        XCTAssertEqual(settings.quality(library: 1, kind: .episode), ._720p)
        XCTAssertEqual(settings.quality(library: 1, kind: .song), .aac256)
        XCTAssertEqual(settings.quality(library: 1, kind: .video), ._720p)
        XCTAssertEqual(settings.quality(DownloadLibrary(id: 2, name: "Music", kind: .music)), .aac256)
        settings.qualities = [1: ._480p]
        XCTAssertEqual(settings.quality(library: 1, kind: .movie), ._480p)
        XCTAssertEqual(settings.quality(library: 2, kind: .movie), ._1080p)
    }

    func testADownloadTakesEachTitlesLibraryQuality() async throws {
        var settings = store.settings(1)
        settings.qualities = [3: ._480p]
        store.setSettings(settings, for: 1)
        harness.resolves["item/\(UID.n(10))"] = [Fixtures.downloadTitle(101, "episode", library: 2)]
        harness.resolves["playlist/\(UID.n(4))"] = [
            Fixtures.downloadTitle(20, "movie", library: 1), Fixtures.downloadTitle(30, "movie", library: 3),
            Fixtures.downloadTitle(5, "song", library: 4),
        ]
        try await harness.download(.show(10))
        try await harness.download(.init(scope: .playlist, id: 4, name: "Mix", standing: true))

        XCTAssertEqual(store.titles[101]?.quality, ._720p)
        XCTAssertEqual(store.titles[20]?.quality, ._1080p)
        XCTAssertEqual(store.titles[30]?.quality, ._480p)
        XCTAssertEqual(store.titles[5]?.quality, .aac256)
        XCTAssertEqual(store.request(.show(10), profile: 1)?.titles, [101])
        XCTAssertEqual(
            store.request(.init(scope: .playlist, id: 4, name: "Mix", standing: true), profile: 1)?.titles,
            [20, 30, 5],
            "play order holds across the qualities")
        let claimed = harness.transport.sent.filter { $0.path.hasSuffix("/downloads/batch") }.compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any])?["quality"] as? String
        }
        XCTAssertEqual(Set(claimed), ["720p", "1080p", "480p", "aac256"])
        let resolves = harness.transport.sent.filter { $0.path.hasSuffix("/downloads/resolve") }
        XCTAssertEqual(resolves.count, 2, "one resolve per download, whatever qualities its titles take")
    }
}
