import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A playlist page's controls read its play order: the rows that play, their titles, the marked entry, watched.
final class ContainerRowsTests: XCTestCase {
    private let rows = [
        Fixtures.decode(Fixtures.row(entry: 1, item: 20, kind: "movie"), as: PlayOrderRow.self),
        Fixtures.decode(Fixtures.row(entry: 2, song: 30), as: PlayOrderRow.self),
        Fixtures.decode(
            #"{"entryId":"\#(UID.n(3))","itemId":"\#(UID.n(70))","kind":"video","#
                + #""video":\#(Fixtures.video(70, "Gears", watched: true))}"#, as: PlayOrderRow.self),
        Fixtures.decode(Fixtures.row(entry: 4, item: 22, kind: "movie"), as: PlayOrderRow.self),
    ]

    func testOnlyRowsWithATitleOrVideoPlayInOrder() {
        let order = PlayOrderRows(rows)
        XCTAssertEqual(order.ids, [20, 70, 22])
        XCTAssertEqual(order.titles, ["Item \(UID.n(20))", "Gears", "Item \(UID.n(22))"])
        XCTAssertEqual(order.items.map(\.id), [20, 70, 22])
    }

    func testTheMarkerSitsOnTheEntryOfTheCurrentRow() {
        let order = PlayOrderRows(rows)
        XCTAssertEqual(order.entry(at: 1), 3, "the song row does not count")
        XCTAssertEqual(order.entry(at: 2), 4)
        XCTAssertNil(order.entry(at: 3))
        XCTAssertNil(order.entry(at: nil))
    }

    func testWatchedReadsAVideoByItsOwnMarkAndATitleByTheCatalog() {
        let order = PlayOrderRows(rows)
        let none = Catalog(items: order.items.filter { $0.id != 70 })
        XCTAssertEqual(order.watchStatus(none), .partial, "the video alone is watched")
        let both = Catalog(
            items: none.items.values.map { $0 },
            watch: [20, 22].map { Fixtures.decode(Fixtures.watch($0, watched: true), as: WatchState.self) })
        XCTAssertEqual(order.watchStatus(both), .watched)
        XCTAssertEqual(PlayOrderRows([rows[0], rows[3]]).watchStatus(none), .unwatched)
    }

    func testYouTubeOffersPlaylistsAsTheGridsDoThenStations() {
        XCTAssertEqual(
            YouTubeView.views(playlists: true),
            [.board(.videos), .board(.channels), .playlists, .stations])
        XCTAssertEqual(YouTubeView.views(playlists: false).map(\.title), ["Videos", "Channels", "Stations"])
    }
}
