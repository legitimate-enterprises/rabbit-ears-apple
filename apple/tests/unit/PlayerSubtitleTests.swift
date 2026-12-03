import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension PlayerModelTests {
    func testSubtitlesComeFromTheSidecarAndCanBeTurnedOff() async throws {
        try serveSubtitles()
        await model.start()
        XCTAssertEqual(model.cue(at: 2), "4.vtt")
        await model.selectSubtitles(.off)
        XCTAssertNil(model.cue(at: 2))
        XCTAssertEqual(
            transport.json(.put, "/playback/sessions/\(UID.n(7))/tracks")?.keys.contains("subtitleTrackId"), false)
        await model.selectSubtitles(.forcedOnly)
        XCTAssertEqual(model.cue(at: 2), "4.vtt")
    }

    func testNextSubtitlesStepsThroughTheMenuInOrder() async throws {
        try serveSubtitles()
        await model.start()
        var seen: [PlayerModel.SubtitleChoice] = []
        for _ in 0..<5 {
            await model.nextSubtitles()
            seen.append(model.subtitleChoice)
        }
        XCTAssertEqual(seen, [.track(4), .track(5), .track(6), .off, .forcedOnly])
        await model.nextSubtitles(offeringTracks: false)
        XCTAssertEqual(model.subtitleChoice, .off, "without tracks it is Off and Forced only")
    }

    func testTheForcedTracksLateTextNeverReplacesATrackPickedMeanwhile() async throws {
        try serveSubtitles()
        let gate = Gate()
        let model = PlayerModel(
            client: server.client(token: "t", transport: transport), replica: replica, endpoint: server, profileId: 2,
            item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self), output: output,
            capabilities: capabilities,
            fetchText: { url in
                if url.lastPathComponent == "4.vtt" { try await gate.wait() }
                return "WEBVTT\n\n00:00:01.000 --> 00:00:09.000\n\(url.lastPathComponent)\n"
            })
        let starting = Task { await model.start() }
        for _ in 0..<500 where model.stream == nil { try await Task.sleep(for: .milliseconds(2)) }
        await model.selectSubtitles(.track(5))
        XCTAssertEqual(model.cue(at: 2), "5.vtt")
        gate.open()
        await starting.value
        XCTAssertEqual(model.cue(at: 2), "5.vtt")
    }
}

extension OfflineBrowseTests {
    /// A file on the device shows only the sidecars downloaded with it,
    /// whatever else the file holds, online or not.
    func testAFileOnTheDeviceListsOnlyItsDownloadedSidecars() async throws {
        store.ledger.titles[20]?.subtitles = [
            StoredSubtitle(trackId: 5, language: "eng", title: "SDH", isForced: false, file: "20-5.vtt")
        ]
        let stream = UID.n(1)
        try await harness.replica.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO media_file(id, size_bytes) VALUES (?, 1)", arguments: [stream])
            for number in [5, 6] {
                try db.execute(
                    sql: """
                        INSERT INTO track(id, media_file_id, stream_index, kind, codec, language, is_default,
                            is_forced, subtitle_is_text) VALUES (?, ?, ?, 'subtitle', 'subrip', 'eng', 0, 0, 1)
                        """, arguments: [UID.n(200 + number), stream, number])
            }
        }
        let item = Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self)
        for online in [true, false] {
            if !online { harness.goOffline() }
            let player = PlayerModel(
                client: harness.client, replica: harness.replica, endpoint: harness.endpoint, profileId: 1,
                item: item, output: FakeOutput(), capabilities: FakeCapabilities(), fetchText: { _ in "" })
            await player.start(positionMs: 0)
            XCTAssertEqual(player.stream.map { URL(string: $0.streamUrl)?.isFileURL }, true)
            XCTAssertEqual(player.subtitleTracks.map(\.id), [5], online ? "online" : "offline")
            XCTAssertEqual(player.subtitleTracks.first?.title, "SDH")
        }
    }
}
