import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// The tracks a player picks itself by the profile's languages.
final class TrackPickTests: XCTestCase {
    private func audio(_ id: UID, _ language: String?, isDefault: Bool = false) -> Track {
        Track(
            id: id, streamIndex: 0, kind: .audio, codec: "aac", language: language, isDefault: isDefault,
            isForced: false)
    }

    private struct Sub {
        let id: Int
        let language: String?
        let forced: Bool
    }

    private func pick(_ subs: [Sub], language: String?, audio: String?) -> Int? {
        TrackPick.subtitle(subs, language: language, audio: audio) { ($0.language, $0.forced) }?.id
    }

    func testAudioIsTheFirstTrackInTheLanguageElseTheDefault() {
        let tracks = [audio(1, "eng", isDefault: true), audio(2, "fra"), audio(3, "FRA")]
        XCTAssertEqual(TrackPick.audio(tracks, language: "fra")?.id, 2)
        XCTAssertEqual(TrackPick.audio(tracks, language: "Fra")?.id, 2, "languages compare ignoring case")
        XCTAssertEqual(TrackPick.audio(tracks, language: "deu")?.id, 1, "none in it plays the default")
        XCTAssertEqual(TrackPick.audio(tracks, language: nil)?.id, 1)
        XCTAssertEqual(TrackPick.audio(tracks, language: "")?.id, 1, "blank plays the default")
        XCTAssertEqual(
            TrackPick.audio([audio(4, "fra"), audio(5, "eng")], language: nil)?.id, 4, "no default, the first")
    }

    private let subs = [
        Sub(id: 1, language: "fra", forced: true), Sub(id: 2, language: "eng", forced: true),
        Sub(id: 3, language: "eng", forced: false), Sub(id: 4, language: "ENG", forced: false),
    ]

    func testAudioInAnotherLanguageShowsTheFullTrackInTheSubtitleLanguage() {
        XCTAssertEqual(pick(subs, language: "eng", audio: "fra"), 3)
        XCTAssertNil(
            pick(subs.filter { $0.forced || $0.language?.lowercased() != "eng" }, language: "eng", audio: "fra"),
            "with no full track in it, none: never the forced one")
    }

    func testAudioInTheSubtitleLanguageShowsItsForcedTrackElseNone() {
        XCTAssertEqual(pick(subs, language: "eng", audio: "eng"), 2)
        XCTAssertEqual(pick(subs, language: "eng", audio: "ENG"), 2, "languages compare ignoring case")
        XCTAssertNil(pick(subs.filter { !$0.forced }, language: "eng", audio: "eng"))
    }

    func testUntaggedAudioCountsAsInTheSubtitleLanguage() {
        XCTAssertEqual(pick(subs, language: "eng", audio: nil), 2)
        XCTAssertEqual(pick(subs, language: "eng", audio: "und"), 2)
        XCTAssertEqual(pick(subs, language: "eng", audio: ""), 2)
    }

    func testNoTrackInTheSubtitleLanguageShowsNone() {
        XCTAssertNil(pick(subs, language: "deu", audio: "fra"))
        XCTAssertNil(pick(subs, language: "deu", audio: "deu"))
    }

    func testBlankShowsAForcedTrackOnlyOneInTheAudiosLanguageFirst() {
        XCTAssertEqual(pick(subs, language: nil, audio: "eng"), 2)
        XCTAssertEqual(pick(subs, language: "", audio: "deu"), 1, "else the first forced")
        XCTAssertNil(pick(subs.filter { !$0.forced }, language: nil, audio: "eng"), "never a full track")
    }
}
