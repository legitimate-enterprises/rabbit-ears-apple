import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// What the Mac app makes of a playlist's or collection's place: the row its marker is on, where a
/// row plays from, what Skip to next sends, and a playlist's own controls.
final class ContainerControlsTests: XCTestCase {
    /// Entries 10, 11 (a show of two rows) and 12, playing items 20 to 23.
    private func order(at index: Int, _ status: ContainerPlace.Status) -> ContainerOrder {
        ContainerOrder(
            itemIds: [20, 21, 22, 23], entryIds: [10, 11, 11, 12], titles: ["A", "B", "C", "D"],
            place: ContainerPlace(status: status, index: index, count: 4, itemId: nil))
    }

    func testTheMarkerSitsOnTheEntryHoldingThePlacesRow() {
        XCTAssertEqual(order(at: 2, .resuming).currentEntry, 11, "the show's second row is its entry's")
        XCTAssertEqual(order(at: 3, .next).currentEntry, 12)
    }

    func testACompleteOrMissingPlaceMarksNoRow() {
        XCTAssertNil(order(at: 4, .complete).currentEntry)
        var none = order(at: 0, .next)
        none.place = nil
        XCTAssertNil(none.currentEntry)
        XCTAssertNil(none.skip)
    }

    func testARowPlaysFromItsEntrysFirstRow() {
        let order = order(at: 0, .next)
        XCTAssertEqual(order.start(of: 11), 1)
        XCTAssertEqual(order.start(of: 12), 3)
        XCTAssertNil(order.start(of: 99))
    }

    func testSkipSendsTheCurrentRowAndTheNextOnesItem() throws {
        let middle = try XCTUnwrap(order(at: 1, .resuming).skip)
        XCTAssertEqual(middle.index, 1)
        XCTAssertEqual(middle.itemId, 21)
        XCTAssertEqual(middle.next, 22)
        let last = try XCTUnwrap(order(at: 3, .next).skip)
        XCTAssertEqual(last.itemId, 23)
        XCTAssertNil(last.next, "past the last row it completes")
    }

    func testPlayResumesAtThePlaceWithItsSpan() {
        let play = order(at: 2, .resuming).play
        XCTAssertEqual(play.label, "Resume")
        XCTAssertEqual(play.index, 2)
        XCTAssertEqual(play.span, "3 of 4 · C")
    }

    func testWatchTogetherPlaysTheItemPlayWould() {
        XCTAssertEqual(order(at: 2, .resuming).playItemId, 22)
        var none = order(at: 0, .next)
        none.place = nil
        XCTAssertEqual(none.playItemId, 20, "without a place, the first row")
        XCTAssertNil(ContainerOrder(rows: []).playItemId)
    }

    private func playlist(
        _ access: Components.Schemas.PlaylistAccess, smart: Bool = false, kind: PlaylistKind = .movies,
        unwatched: Int? = nil
    ) -> Playlist {
        Playlist(
            id: 1, profileId: 2, name: "List", access: access, smart: smart, kind: kind, itemCount: 3,
            unwatchedCount: unwatched, durationMs: 0, createdAt: .now, modifiedAt: .now)
    }

    func testOnlyTheOwnerHasTheOwnerSectionAndOnlyASmartOneEditsRules() {
        XCTAssertEqual(
            PlaylistOwnerActions(playlist(.owner, smart: true)),
            PlaylistOwnerActions(share: true, editRules: true, rename: true, delete: true))
        XCTAssertEqual(
            PlaylistOwnerActions(playlist(.owner)),
            PlaylistOwnerActions(share: true, editRules: false, rename: true, delete: true))
        XCTAssertNil(PlaylistOwnerActions(playlist(.write)))
        XCTAssertNil(PlaylistOwnerActions(playlist(.read)))
    }

    func testVideoPlaylistsCarryAWatchMarkAndMusicNone() {
        XCTAssertNil(playlist(.owner, kind: .music, unwatched: 3).watchStatus)
        XCTAssertEqual(playlist(.owner, kind: .youtube, unwatched: 0).watchStatus, .watched)
        XCTAssertEqual(playlist(.owner, kind: .tv, unwatched: 2).watchStatus, .partial)
        XCTAssertEqual(playlist(.owner, kind: .movies, unwatched: 3).watchStatus, .unwatched)
    }
}
