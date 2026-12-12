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

    func testAFullSidecarTheServerPickedShowsAsThatTrack() async throws {
        try serveSubtitles()
        transport.routes["POST /playback/sessions"] = (
            .created,
            Fixtures.stream(
                sidecars: #"{"trackId":"\#(UID.n(5))","language":"eng","format":"webvtt","forced":false,"#
                    + #""url":"/api/v2/streams/k1/0/subtitles/5.vtt"}"#)
        )
        await model.start()
        XCTAssertEqual(model.subtitleChoice, .track(5), "the menu shows the server's pick by the profile's languages")
        XCTAssertEqual(model.cue(at: 2), "5.vtt")
    }

    /// Profile 2 hears French first; the file holds English, its default, then French.
    func testAFilePlayedWholePlaysTheAudioInTheProfilesLanguage() async throws {
        try serveFile { db in
            try db.account(2, "Robin")
            try db.execute(sql: "UPDATE account SET audio_language = 'FRA' WHERE id = ?", arguments: [UID.n(2)])
            for (number, language) in [(3, "eng"), (4, "fra")] {
                try db.execute(
                    sql: """
                        INSERT INTO track(id, media_file_id, stream_index, kind, codec, language, is_default, is_forced)
                        VALUES (?, ?, ?, 'audio', 'aac', ?, ?, 0)
                        """, arguments: [UID.n(number), UID.n(1), number, language, number == 3])
            }
        }
        await model.start()
        XCTAssertEqual(output.audioPicks, [[1, 2]])

        try await replica?.write { try $0.execute(sql: "UPDATE account SET audio_language = NULL") }
        output = FakeOutput()
        model = dune()
        await model.start()
        XCTAssertEqual(output.audioPicks, [], "blank leaves the player its own")
        await model.start(audioTrackId: 4)
        XCTAssertEqual(output.audioPicks, [[1, 2]], "a track picked plays as the server streams it")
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
    /// Avery's subtitles are English; the file's audio is French, so its
    /// full English track shows, and the forced one under English audio.
    func testAFileOnTheDeviceShowsSubtitlesByTheProfilesLanguages() async throws {
        store.ledger.titles[20]?.subtitles = [
            StoredSubtitle(trackId: 4, language: "eng", title: nil, isForced: true, file: "20-4.vtt"),
            StoredSubtitle(trackId: 5, language: "eng", title: "SDH", isForced: false, file: "20-5.vtt"),
        ]
        let item = Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self)
        for (audio, shown) in [("fra", PlayerModel.SubtitleChoice.track(5)), ("eng", .forcedOnly)] {
            try await harness.replica.write { db in
                try db.execute(sql: "UPDATE account SET subtitle_language = 'eng'")
                try db.execute(
                    sql: "INSERT OR IGNORE INTO media_file(id, size_bytes) VALUES (?, 1)", arguments: [UID.n(1)])
                try db.execute(sql: "DELETE FROM track")
                try db.execute(
                    sql: """
                        INSERT INTO track(id, media_file_id, stream_index, kind, codec, language, is_default,
                            is_forced) VALUES (?, ?, 1, 'audio', 'aac', ?, 1, 0)
                        """, arguments: [UID.n(3), UID.n(1), audio])
            }
            let player = PlayerModel(
                client: harness.client, replica: harness.replica, endpoint: harness.endpoint, profileId: 1,
                item: item, output: FakeOutput(), capabilities: FakeCapabilities(),
                fetchText: { url in "WEBVTT\n\n00:00:01.000 --> 00:00:09.000\n\(url.lastPathComponent)\n" })
            await player.start(positionMs: 0)
            XCTAssertEqual(player.subtitleChoice, shown, audio)
            XCTAssertEqual(player.cue(at: 2), shown == .forcedOnly ? "20-4.vtt" : "20-5.vtt", audio)
        }
    }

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
