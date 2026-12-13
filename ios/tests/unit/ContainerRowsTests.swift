import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A playlist page's rows against its play order: where the marker sits, where a tapped row plays from,
/// and what Play's span names.
final class ContainerRowsTests: XCTestCase {
    /// Entry 7 is a show of two episode rows, between movie entries 5 and 9.
    private let rows: [PlayOrderRow] = [
        PlayOrderRow(
            entryId: 5, itemId: 50, kind: .movie,
            item: Fixtures.decode(Fixtures.item(50, "movie", "Alien"), as: Item.self)),
        PlayOrderRow(
            entryId: 7, itemId: 71, kind: .episode,
            item: Fixtures.decode(Fixtures.item(71, "episode", "Pilot", season: 1, episode: 1), as: Item.self)),
        PlayOrderRow(
            entryId: 7, itemId: 72, kind: .episode,
            item: Fixtures.decode(Fixtures.item(72, "episode", "Second", season: 1, episode: 2), as: Item.self)),
        PlayOrderRow(
            entryId: 9, itemId: 90, kind: .movie,
            item: Fixtures.decode(Fixtures.item(90, "movie", "Aliens"), as: Item.self)),
    ]

    func testTheMarkerSitsOnTheEntryHoldingTheCurrentRow() {
        XCTAssertEqual(rows.entry(at: 0), 5)
        XCTAssertEqual(rows.entry(at: 2), 7)
        XCTAssertEqual(rows.entry(at: 3), 9)
    }

    func testNoMarkerOnceCompleteOrPastTheEnd() {
        XCTAssertNil(rows.entry(at: nil))
        XCTAssertNil(rows.entry(at: 4))
    }

    func testATappedEntryPlaysFromItsFirstRow() {
        XCTAssertEqual(rows.firstRow(of: 5), 0)
        XCTAssertEqual(rows.firstRow(of: 7), 1)
        XCTAssertEqual(rows.firstRow(of: 9), 3)
        XCTAssertNil(rows.firstRow(of: 8))
    }

    func testPlaysSpanNamesTheCurrentRowsTitle() {
        XCTAssertEqual(rows.titles, ["Alien", "Pilot", "Second", "Aliens"])
        let play = ContainerPlay(
            place: ContainerPlace(status: .resuming, index: 2, count: 4, itemId: 72), titles: rows.titles)
        XCTAssertEqual(play.label, "Resume")
        XCTAssertEqual(play.span, "3 of 4 · Second")
        XCTAssertEqual(rows.entry(at: play.index), 7)
    }
}
