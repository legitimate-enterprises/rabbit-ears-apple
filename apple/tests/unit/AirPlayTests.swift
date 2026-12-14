import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension PlayerModelTests {
    private var displayPath: String { "/playback/sessions/\(UID.n(7))/display" }

    func testAPlayerAlreadyOnAirPlayStartsWithTheAirPlayTarget() async throws {
        output.isExternal = true
        await model.start()
        let snapshot = try XCTUnwrap(transport.json(.post, "/playback/sessions")?["snapshot"] as? [String: Any])
        XCTAssertEqual((snapshot["display"] as? [String: Any])?["target"] as? String, "airplay")
    }

    func testEveryAirPlayChangeSendsTheDisplayAndARestartReloadsAtItsPosition() async throws {
        transport.routes["PUT \(displayPath)"] =
            (
                .ok,
                Fixtures.update(
                    "restart", Fixtures.stream(url: "/api/v2/streams/k2/1/master.m3u8", position: 61_000))
            )
        await model.start()
        XCTAssertNil(
            transport.json(.post, "/playback/sessions")?["snapshot"].flatMap { snapshot in
                ((snapshot as? [String: Any])?["display"] as? [String: Any])?["target"]
            })
        output.isExternal = true
        output.onExternalChange?()
        for _ in 0..<200 where output.loaded.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(transport.json(.put, displayPath)?["target"] as? String, "airplay")
        XCTAssertEqual(output.loaded.last?.0.lastPathComponent, "master.m3u8")
        XCTAssertEqual(output.loaded.last?.1, 61)

        output.isExternal = false
        await model.externalChanged()
        XCTAssertEqual(transport.paths(.put).filter { $0 == displayPath }.count, 2)
        XCTAssertNil(transport.json(.put, displayPath)?["target"], "back on this screen, no target")
        XCTAssertEqual(output.loaded.count, 3)
    }

    func testOnAirPlayTheReceiverDrawsTheSubtitleRenditionInsteadOfTheOverlay() async throws {
        try serveSubtitles()
        let forced =
            #"{"trackId":"\#(UID.n(4))","language":"eng","format":"webvtt","forced":true,"#
            + #""url":"/api/v2/streams/k1/0/subtitles/4.vtt"}"#
        transport.routes["PUT \(displayPath)"] = (.ok, Fixtures.update("continue", Fixtures.stream(sidecars: forced)))
        await model.start()
        XCTAssertEqual(model.cue(at: 2), "4.vtt")
        XCTAssertEqual(output.renditions.last ?? nil, nil)

        output.isExternal = true
        await model.externalChanged()
        XCTAssertNil(model.cue(at: 2), "the receiver draws them")
        XCTAssertEqual(output.renditions.last??.position, 0, "the forced track is the first text track")

        await model.selectSubtitles(.track(5))
        XCTAssertEqual(output.renditions.last??.position, 1, "a pick on AirPlay follows there")
        await model.selectSubtitles(.off)
        XCTAssertEqual(output.renditions.last ?? nil, nil, "off selects none")

        await model.selectSubtitles(.track(5))
        output.isExternal = false
        await model.externalChanged()
        XCTAssertEqual(output.renditions.last ?? nil, nil, "back on this screen the rendition goes")
        XCTAssertEqual(model.cue(at: 2), "5.vtt", "and the overlay draws again")
    }
}

final class SubtitleRenditionTests: XCTestCase {
    private func track(_ id: UID, text: Bool?, title: String? = nil, language: String? = "eng") -> Track {
        Track(
            id: id, streamIndex: Int(id.description.suffix(2)) ?? 0, kind: text == nil ? .audio : .subtitle,
            codec: "subrip", language: language, title: title, isDefault: false, isForced: false,
            subtitleIsText: text)
    }

    func testARenditionIsTheTracksPlaceAmongTheFilesTextSubtitles() throws {
        let tracks = [
            track(1, text: nil), track(2, text: false), track(3, text: true, title: "English SDH"),
            track(4, text: true, language: "fra"),
        ]
        let rendition = try XCTUnwrap(SubtitleRendition(track: 4, in: tracks))
        XCTAssertEqual(rendition.index(in: [("English SDH", "en"), ("fra", "fr")]), 1)
        XCTAssertNil(SubtitleRendition(track: 2, in: tracks), "a bitmap track has no rendition")
        XCTAssertNil(SubtitleRendition(track: 9, in: tracks))
    }

    func testAGroupOfAnotherSizeMatchesByNameAndLanguage() throws {
        let tracks = [track(3, text: true, title: "English SDH"), track(4, text: true, language: "fra")]
        let french = try XCTUnwrap(SubtitleRendition(track: 4, in: tracks))
        let options: [(name: String, language: String?)] = [("CC1", "en"), ("English SDH", "en"), ("fra", "fr")]
        XCTAssertEqual(french.index(in: options), 2, "fra and fr are one language")
        XCTAssertNil(french.index(in: [("CC1", "en")]))
        let sdh = try XCTUnwrap(SubtitleRendition(track: 3, in: tracks))
        XCTAssertNil(sdh.index(in: [("English SDH", "de"), ("x", nil), ("y", nil)]), "the language must agree too")
    }
}
