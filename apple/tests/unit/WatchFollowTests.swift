import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// The hub hears only the active profile's watch changes, and a screen
/// reads again for one as `WatchPace` decides.
@MainActor
final class WatchFollowTests: XCTestCase {
    let start = ContinuousClock.now

    private func at(_ seconds: Int) -> ContinuousClock.Instant { start.advanced(by: .seconds(seconds)) }

    private func watched(_ keys: Replica.Key...) -> Replica.Change { rows(.watched, ["watch_state": Set(keys)]) }

    func testAnotherProfilesWatchChangeReachesNoConsumerAndNoneWithNoProfileActive() async {
        let live = LiveFeed()
        let heard = Task { [live] in
            var changes: [Replica.Change] = []
            for await change in live.changes() {
                changes.append(change)
                if changes.count == 3 { return changes }
            }
            return changes
        }
        await Task.yield()

        live.changed(watched(key(2, 20)), heardBy: 1)
        live.changed(watched(key(1, 20)), heardBy: nil)
        let mixed = rows(.watched, ["playlist_progress": [key(2, 5)], "watch_state": [key(1, 21), key(2, 22)]])
        live.changed(mixed, heardBy: 1)
        live.changed(rows(.playlists, ["playlist": [key(5)]]), heardBy: nil)
        live.changed(Replica.Change(group: .watched, scope: .all), heardBy: 1)

        let changes = await heard.value
        XCTAssertEqual(
            changes,
            [
                watched(key(1, 21)), rows(.playlists, ["playlist": [key(5)]]),
                Replica.Change(group: .watched, scope: .all),
            ])
        XCTAssertEqual(live.watched, 2)
        XCTAssertEqual(live.playlists, 1)
    }

    func testAWatchChangeNamesWhatItChangedSinceACount() {
        let live = LiveFeed()
        live.changed(watched(key(1, 20)), heardBy: 1)
        live.changed(rows(.watched, ["playlist_progress": [key(1, 5)]]), heardBy: 1)

        XCTAssertTrue(live.watchChanged([20], since: 0))
        XCTAssertFalse(live.watchChanged([20], since: 1), "only the place of playlist 5 changed since")
        XCTAssertTrue(live.watchChanged([5], since: 1))
        XCTAssertFalse(live.watchChanged([30], since: 0))
        XCTAssertFalse(live.watchChanged([20], since: 2), "nothing since")

        live.changed(Replica.Change(group: .watched, scope: .all), heardBy: 1)
        XCTAssertTrue(live.watchChanged([30], since: 2), "everything names every one")

        for item in 100..<(100 + LiveFeed.watchLogLimit) { live.changed(watched(key(1, UID.n(item))), heardBy: 1) }
        XCTAssertTrue(live.watchChanged([30], since: 0), "changes no longer kept may have named it")
    }

    func testAScreenOfItemsRefreshesForAChangeNamingOneAndPassesOverAnyOther() {
        let live = LiveFeed()
        var pace = WatchPace()
        XCTAssertNil(pace.wait(live.watched, named: false, paced: false, at: at(0)), "it read as it came into view")

        live.changed(watched(key(1, 30)), heardBy: 1)
        var named = live.watchChanged([20], since: pace.seen ?? 0)
        XCTAssertNil(pace.wait(live.watched, named: named, paced: false, at: at(1)))

        live.changed(watched(key(1, 20)), heardBy: 1)
        named = live.watchChanged([20], since: pace.seen ?? 0)
        XCTAssertEqual(pace.wait(live.watched, named: named, paced: false, at: at(2)), .zero)
    }

    func testAListReadsAgainAtMostOnceAMinuteInViewButAtOnceForAChangeNamingWhatItShows() {
        var pace = WatchPace()
        XCTAssertNil(pace.wait(0, named: false, paced: true, at: at(0)))

        XCTAssertEqual(pace.wait(1, named: false, paced: true, at: at(10)), .seconds(50))
        XCTAssertEqual(pace.wait(2, named: false, paced: true, at: at(30)), .seconds(30), "to the same deadline")
        pace.read(2, at: at(60))
        XCTAssertNil(pace.wait(2, named: false, paced: true, at: at(61)), "nothing since")
        XCTAssertEqual(pace.wait(3, named: false, paced: true, at: at(75)), .seconds(45))
        XCTAssertEqual(pace.wait(3, named: true, paced: true, at: at(76)), .zero)
        pace.read(3, at: at(76))
        XCTAssertEqual(pace.wait(4, named: false, paced: true, at: at(200)), .zero, "a minute has passed")
    }

    func testAChangeHeardAwayReadsOnceBackInView() {
        var pace = WatchPace()
        _ = pace.wait(0, named: false, paced: true, at: at(0))
        pace.left(0)
        XCTAssertNil(pace.wait(0, named: false, paced: true, at: at(5)), "nothing heard away")

        pace.left(0)
        XCTAssertEqual(pace.wait(1, named: false, paced: true, at: at(10)), .zero)
        pace.read(1, at: at(10))
        XCTAssertNil(pace.wait(1, named: false, paced: true, at: at(11)))
        XCTAssertEqual(pace.wait(2, named: false, paced: true, at: at(12)), .seconds(58), "in view, paced again")
    }

    func testAMarkMadeHereReadsAPacedListAtOnceAndPassesOverAScreenOfItems() {
        var pace = WatchPace()
        XCTAssertNil(pace.wait(0, marks: 3, named: false, paced: true, at: at(0)))
        XCTAssertEqual(pace.wait(1, marks: 3, named: false, paced: true, at: at(10)), .seconds(50), "made elsewhere")
        XCTAssertEqual(pace.wait(1, marks: 4, named: false, paced: true, at: at(11)), .zero, "made here")
        pace.read(1, marks: 4, at: at(11))
        XCTAssertEqual(pace.wait(2, marks: 4, named: false, paced: true, at: at(12)), .seconds(59))

        var screen = WatchPace()
        _ = screen.wait(0, marks: 3, named: false, paced: false, at: at(0))
        XCTAssertNil(screen.wait(1, marks: 4, named: false, paced: false, at: at(1)), "unless it names what it shows")
    }

    func testOnlyAListSortedOrFilteredByWatchStateFollowsIt() {
        XCTAssertFalse(LibraryList.movies.followsWatch(sort: .title, filters: [.favorites]))
        XCTAssertFalse(LibraryList.videos.followsWatch(sort: .newest, filters: [.downloaded]))
        XCTAssertFalse(LibraryList.albums.followsWatch(sort: .recentlyAdded, filters: []))
        XCTAssertTrue(LibraryList.movies.followsWatch(sort: .lastWatched, filters: []))
        XCTAssertTrue(LibraryList.shows.followsWatch(sort: .title, filters: [.inProgress]))
        XCTAssertTrue(LibraryList.videos.followsWatch(sort: .recentlyPlayed, filters: []))
        XCTAssertTrue(LibraryList.videos.followsWatch(sort: .newest, filters: [.unwatched]))
        XCTAssertTrue(LibraryList.channels.followsWatch(sort: .title, filters: []), "each channel's unwatched mark")
    }

    func testAListHeldBetweenReadsOrdersByTheWatchStatesItHolds() {
        let dune = Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self)
        let heat = Fixtures.decode(Fixtures.item(22, "movie", "Heat"), as: Item.self)
        var catalog = Catalog(items: [dune, heat])
        let held = catalog.watch
        catalog.record(WatchState(itemId: 20, positionMs: 0, watched: true, playCount: 1, changedAt: Date()))

        XCTAssertEqual(catalog.grid(.movie, filters: [.unwatched]).map(\.id), [22])
        XCTAssertEqual(catalog.holding(held).grid(.movie, filters: [.unwatched]).map(\.id).sorted(), [20, 22])
        XCTAssertTrue(catalog.holding(nil).isWatched(20))
    }
}
