import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class WatchStatusTests: XCTestCase {
    private func catalog(_ items: [String], watch: [String] = []) -> Catalog {
        Catalog(
            items: items.map { Fixtures.decode($0, as: Item.self) },
            watch: watch.map { Fixtures.decode($0, as: Components.Schemas.WatchState.self) })
    }

    /// Show 10 over seasons 11 and 12; episodes 101, 102 in 11 and 201 in 12; movie 20.
    private func sample(watch: [String] = []) -> Catalog {
        catalog(
            [
                Fixtures.item(10, "show", "Show"),
                Fixtures.item(11, "season", "S1", parent: 10, season: 1),
                Fixtures.item(12, "season", "S2", parent: 10, season: 2),
                Fixtures.item(101, "episode", "A", parent: 11, season: 1, episode: 1, runtime: 50),
                Fixtures.item(102, "episode", "B", parent: 11, season: 1, episode: 2, runtime: 50),
                Fixtures.item(201, "episode", "C", parent: 12, season: 2, episode: 1, runtime: 50),
                Fixtures.item(20, "movie", "Movie", runtime: 100),
                Fixtures.item(13, "season", "Empty", parent: 10, season: 3),
            ], watch: watch)
    }

    func testASingleTitleIsUnwatchedPartialOrWatched() {
        XCTAssertEqual(sample().watchStatus(20), .unwatched)
        XCTAssertEqual(sample(watch: [Fixtures.watch(20, position: 5)]).watchStatus(20), .partial)
        XCTAssertEqual(sample(watch: [Fixtures.watch(20, watched: true)]).watchStatus(20), .watched)
        XCTAssertEqual(sample(watch: [Fixtures.watch(20, position: 5, watched: true)]).watchStatus(20), .watched)
        XCTAssertEqual(sample(watch: [Fixtures.watch(101, position: 5)]).watchStatus(101), .partial)
    }

    func testAContainerWithNothingStartedIsUnwatched() {
        XCTAssertEqual(sample().watchStatus(10), .unwatched)
        XCTAssertEqual(sample().watchStatus(11), .unwatched)
    }

    func testAContainerWithOneChildInProgressAndNoneWatchedIsPartial() {
        let catalog = sample(watch: [Fixtures.watch(201, position: 5)])
        XCTAssertEqual(catalog.watchStatus(12), .partial)
        XCTAssertEqual(catalog.watchStatus(10), .partial)
        XCTAssertEqual(catalog.watchStatus(11), .unwatched)
    }

    func testAContainerWithSomeWatchedIsPartialAndWithAllWatchedIsWatched() {
        let some = sample(watch: [Fixtures.watch(101, watched: true)])
        XCTAssertEqual(some.watchStatus(11), .partial)
        XCTAssertEqual(some.watchStatus(10), .partial)
        let all = sample(watch: [101, 102, 201].map { Fixtures.watch($0, watched: true) })
        XCTAssertEqual(all.watchStatus(11), .watched)
        XCTAssertEqual(all.watchStatus(10), .watched)
    }

    func testAContainerWithNoEpisodesIsWatched() {
        XCTAssertEqual(sample().watchStatus(13), .watched)
    }

    func testTheDetailButtonShowsAndSetsWhatTheStatusCalls() {
        XCTAssertEqual(
            [WatchStatus.unwatched, .partial, .watched].map(\.buttonSymbol),
            ["circle.fill", "circle.lefthalf.filled", "circle"])
        XCTAssertEqual(
            [WatchStatus.unwatched, .partial, .watched].map(\.buttonLabel),
            ["Mark as watched", "Mark as watched", "Mark as unwatched"])
        XCTAssertEqual([WatchStatus.unwatched, .partial, .watched].map(\.toggled), [true, true, false])
        XCTAssertEqual(
            [WatchStatus.unwatched, .partial, .watched].map(\.dotLabel), ["Unwatched", "Partly watched", nil])
        XCTAssertNil(WatchStatus.watched.dotSymbol)
    }

    func testCollectionsAndChannelsFollowTheirCounts() {
        let catalog = sample(watch: [Fixtures.watch(20, watched: true), Fixtures.watch(21, position: 5)])
        XCTAssertEqual(catalog.watchStatus(ofMovies: [20]), .watched)
        XCTAssertEqual(catalog.watchStatus(ofMovies: [20, 22]), .partial)
        XCTAssertEqual(catalog.watchStatus(ofMovies: [21, 22]), .partial)
        XCTAssertEqual(catalog.watchStatus(ofMovies: [22, 23]), .unwatched)
        XCTAssertEqual(WatchStatus(unwatched: 3, of: 3), .unwatched)
        XCTAssertEqual(WatchStatus(unwatched: 1, of: 3), .partial)
        XCTAssertEqual(WatchStatus(unwatched: 0, of: 3), .watched)
    }
}
