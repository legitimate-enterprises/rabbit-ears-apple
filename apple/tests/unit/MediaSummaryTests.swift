import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class MediaSummaryTests: XCTestCase {
    let file = Fixtures.decode(
        #"{"id":"\#(UID.n(5))","itemId":"\#(UID.n(20))","path":"/media/Dune.Part.Two.2024.2160p.mkv","#
            + #""sizeBytes":24100000000,"fileModifiedAt":"2026-01-01T00:00:00Z","createdAt":"2026-01-01T00:00:00Z","#
            + #""modifiedAt":"2026-01-01T00:00:00Z","container":"mkv","durationMs":9960000,"bitrate":38000000,"#
            + #""chapters":[],"tracks":["#
            + #"{"id":"\#(UID.n(1))","streamIndex":0,"kind":"video","codec":"hevc","profile":"Main 10","width":3840,"#
            + #""height":2160,"hdrFormat":"hdr10","isDefault":true,"isForced":false},"#
            + #"{"id":"\#(UID.n(2))","streamIndex":1,"kind":"audio","codec":"truehd","language":"eng","channels":8,"#
            + #""isDefault":true,"isForced":false},"#
            + #"{"id":"\#(UID.n(3))","streamIndex":2,"kind":"audio","codec":"aac","language":"eng","channels":2,"#
            + #""isDefault":false,"isForced":false},"#
            + #"{"id":"\#(UID.n(4))","streamIndex":3,"kind":"subtitle","codec":"subrip","language":"eng","#
            + #""isDefault":false,"isForced":true,"subtitleIsText":true},"#
            + #"{"id":"\#(UID.n(5))","streamIndex":4,"kind":"subtitle","codec":"hdmv_pgs_subtitle","language":"eng","#
            + #""title":"SDH","isDefault":false,"isForced":false,"subtitleIsText":false}]}"#,
        as: Components.Schemas.MediaFile.self)

    /// Clip (70) has a large file (72) of three tracks and two chapters, and
    /// a small one (73); Kit, a kid, may not see its channel.
    @MainActor
    func testTheReplicaAnswersAnItemsLargestFileWithItsTracksAndChapters() async throws {
        let fixture = ReplicaFixture()
        defer { fixture.remove() }
        let replica = try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.account(3, "Kit", kind: "kid", movies: "PG", tv: "TV-Y")
            try db.library(4, "youtube")
            try db.channel(60, "Workbench Weekly", audience: .adults)
            try db.video(70, "Clip", channel: 60)
            try db.edition(71, of: 70)
            for (file, size) in [(UID.n(73), 10), (72, 24_100_000_000)] {
                try db.execute(
                    sql: "INSERT INTO media_file(id, size_bytes, bitrate) VALUES (?, ?, 38000000)",
                    arguments: [file, size])
                try db.execute(sql: "INSERT INTO edition_file VALUES (?, ?)", arguments: [UID.n(71), file])
            }
            try db.execute(
                sql: """
                    INSERT INTO track(id, media_file_id, stream_index, kind, codec, language, title, is_default,
                        is_forced, width, height, hdr_format, channels, subtitle_is_text)
                    VALUES (?1, ?4, 0, 'video', 'hevc', NULL, NULL, 1, 0, 3840, 2160, 'hdr10', NULL, NULL),
                        (?2, ?4, 1, 'audio', 'eac3', 'eng', NULL, 1, 0, NULL, NULL, NULL, 6, NULL),
                        (?3, ?4, 2, 'subtitle', 'subrip', 'eng', NULL, 0, 1, NULL, NULL, NULL, NULL, 1)
                    """, arguments: [UID.n(1), UID.n(2), UID.n(3), UID.n(72)])
            try db.execute(
                sql: """
                    INSERT INTO chapter(id, media_file_id, position, start_ms, end_ms, title)
                    VALUES (?1, ?3, 1, 60000, 120000, 'End'), (?2, ?3, 0, 0, 60000, 'Opening')
                    """, arguments: [UID.n(4), UID.n(5), UID.n(72)])
        }
        let transport = RoutingTransport()
        func catalog(_ profile: UID) -> CatalogModel {
            CatalogModel(
                client: ServerEndpoint.default.client(token: "t", transport: transport), replica: replica,
                profileId: profile)
        }
        let read = await catalog(1).media(of: 70)
        let summary = try XCTUnwrap(read)
        XCTAssertEqual(summary.id, 72)
        XCTAssertEqual(summary.videoLine, "4K HDR10 · HEVC · 38 Mb/s")
        XCTAssertEqual(summary.audio.map(summary.label), ["English · 5.1"])
        XCTAssertEqual(summary.subtitles.map(summary.label), ["English (forced)"])
        XCTAssertEqual(summary.chapters.map(\.title), ["Opening", "End"])
        XCTAssertEqual(summary.fileLine, "24.1 GB", "the replica names no file")
        let kid = await catalog(3).media(of: 70)
        XCTAssertNil(kid)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testDescribesTheVideo() {
        let summary = MediaSummary(file)
        XCTAssertEqual(summary.videoLine, "4K HDR10 · HEVC · 38 Mb/s")
        XCTAssertEqual(summary.fileLine, "Dune.Part.Two.2024.2160p.mkv · 24.1 GB")
    }

    func testLabelsAudioAndSubtitleTracks() {
        let summary = MediaSummary(file)
        XCTAssertEqual(summary.audio.map(summary.label), ["English · 7.1", "English · Stereo"])
        XCTAssertEqual(summary.defaultAudio?.id, 2)
        XCTAssertEqual(summary.subtitles.map(summary.label), ["English (forced)", "English SDH"])
        XCTAssertEqual(summary.subtitleLine, "English (forced), English SDH")
    }

    func testLabelsAnAudioTrackWithNoLanguageByItsSoundAlone() {
        let tracks = [#""language":"und","channels":2"#, #""channels":6"#, #""language":"""#]
        let json = tracks.enumerated().map { index, extra in
            #"{"id":"\#(UID.n(index))","streamIndex":\#(index),"kind":"audio","codec":"aac","#
                + #""isDefault":false,"isForced":false,"# + extra + "}"
        }
        let file = Fixtures.decode(
            #"{"id":"\#(UID.n(1))","itemId":"\#(UID.n(1))","path":"/m.mkv","sizeBytes":1,"#
                + #""fileModifiedAt":"2026-01-01T00:00:00Z","createdAt":"2026-01-01T00:00:00Z","#
                + #""modifiedAt":"2026-01-01T00:00:00Z","container":"mkv","chapters":[],"tracks":["#
                + json.joined(separator: ",") + "]}",
            as: Components.Schemas.MediaFile.self)
        let summary = MediaSummary(file)
        XCTAssertEqual(summary.audio.map(summary.label), ["Stereo", "5.1", "AAC"])
    }

    /// A file of only subtitle tracks, each `language[/title][/forced]`.
    func line(_ tracks: [String]) -> String {
        let json = tracks.enumerated().map { index, spec in
            let parts = spec.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let title = parts.count > 1 && parts[1] != "forced" ? #","title":"\#(parts[1])""# : ""
            let language = parts[0].isEmpty ? "" : #","language":"\#(parts[0])""#
            return #"{"id":"\#(UID.n(index))","streamIndex":\#(index),"kind":"subtitle","codec":"subrip""#
                + language + title + #","isDefault":false,"isForced":\#(parts.last == "forced")}"#
        }
        let file = Fixtures.decode(
            #"{"id":"\#(UID.n(1))","itemId":"\#(UID.n(1))","path":"/m.mkv","sizeBytes":1,"#
                + #""fileModifiedAt":"2026-01-01T00:00:00Z","createdAt":"2026-01-01T00:00:00Z","#
                + #""modifiedAt":"2026-01-01T00:00:00Z","container":"mkv","chapters":[],"tracks":["#
                + json.joined(separator: ",") + "]}",
            as: Components.Schemas.MediaFile.self)
        return MediaSummary(file).subtitleLine
    }

    func testSubtitleLineNamesEachTrackOnceAndSummarizesMany() {
        XCTAssertEqual(line(["eng"]), "English")
        XCTAssertEqual(line(["eng", "eng/SDH", "spa"]), "English, English SDH, Spanish")
        XCTAssertEqual(line(["eng", "eng/SDH", "spa", "fre", "ger"]), "English, English SDH, +3 other languages")
        XCTAssertEqual(line(["eng", "spa", "spa/SDH", "spa/forced"]), "English, +1 other language")
        XCTAssertEqual(line(["eng", "eng", "eng", "eng"]), "English")
        XCTAssertEqual(line(["spa", "fre", "ger", "ita"]), "4 languages")
        XCTAssertEqual(line(["spa", "spa/SDH", "spa", "spa"]), "Spanish, Spanish SDH")
        XCTAssertEqual(line(["eng/English SDH"]), "English SDH")
        XCTAssertEqual(line(["eng/forced"]), "English (forced)")
    }

    func testSubtitleLineTakesAnyEnglishCodeAndCountsUnknownAsOneLanguage() {
        XCTAssertEqual(line(["EN-us", "en_GB/SDH", "und", "", "spa"]), "English, English SDH, +2 other languages")
        XCTAssertEqual(line(["und", "", "und", "und"]), "Unknown")
    }
}
