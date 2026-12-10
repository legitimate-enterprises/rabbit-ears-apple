import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class SublineTests: XCTestCase {
    private func item(_ json: String, aired: String? = nil) -> Item {
        var item = Fixtures.decode(json, as: Item.self)
        if let aired { item.metadata?.releaseDate = aired }
        return item
    }

    private func catalog(_ items: [Item], watch: [String] = []) -> Catalog {
        Catalog(items: items, watch: watch.map { Fixtures.decode($0, as: Components.Schemas.WatchState.self) })
    }

    func testDurationLeavesOutZeroAndUnknownUnits() {
        XCTAssertEqual(Format.duration(seconds: 6840), "1h 54m")
        XCTAssertEqual(Format.duration(seconds: 7200), "2h")
        XCTAssertEqual(Format.duration(seconds: 1692), "28m 12s")
        XCTAssertEqual(Format.duration(seconds: 45), "45s")
        XCTAssertEqual(Format.duration(seconds: 3605), "1h 5s")
        XCTAssertEqual(Format.duration(minutes: 114), "1h 54m")
        XCTAssertEqual(Format.duration(minutes: 120), "2h")
        XCTAssertEqual(Format.duration(ms: 1_692_400), "28m 12s")
        XCTAssertEqual(Format.duration(ms: 1_080_000), "18m")
        for unknown in [Format.duration(minutes: nil), Format.duration(minutes: 0), Format.duration(ms: nil)] {
            XCTAssertNil(unknown)
        }
        XCTAssertNil(Format.duration(seconds: 0))
    }

    func testAirDateIsNotPaddedAndUnreadableIsMissing() {
        XCTAssertEqual(Format.airDate("1999-10-01"), "Oct 1, 1999")
        XCTAssertEqual(Format.airDate("1999-10-31T00:00:00Z"), "Oct 31, 1999")
        XCTAssertNil(Format.airDate(nil))
        XCTAssertNil(Format.airDate("garbage"))
    }

    func testJoinedDropsMissingPartsWithTheirSeparators() {
        XCTAssertEqual(Format.joined(["1h", nil, "", "2024"]), "1h · 2024")
        XCTAssertEqual(Format.joined([nil, ""]), "")
        XCTAssertEqual(Format.separator, " \u{B7} ")
    }

    func testMovieIsDurationThenYear() {
        XCTAssertEqual(Format.movie(item(Fixtures.item(1, "movie", "Dune", runtime: 166, year: 2024))), "2h 46m · 2024")
        XCTAssertEqual(Format.movie(item(Fixtures.item(1, "movie", "Dune", year: 2024))), "2024")
        XCTAssertEqual(Format.movie(item(Fixtures.item(1, "movie", "Dune", runtime: 120))), "2h")
        XCTAssertEqual(Format.movie(item(Fixtures.item(1, "movie", "Dune"))), "")
    }

    func testShowIsDurationThenSeasonsWithoutSpecialsOrYear() {
        func show(seasons: Int, runtime: Int? = 49) -> String {
            var items = [item(Fixtures.item(10, "show", "Show", runtime: runtime, year: 2014))]
            items += (1...max(seasons, 1)).prefix(seasons).map {
                item(Fixtures.item(UID.n(10 + $0), "season", "S\($0)", parent: 10, season: $0))
            }
            items.append(item(Fixtures.item(20, "season", "Specials", parent: 10, season: 0)))
            let catalog = catalog(items)
            return Format.show(items[0], catalog)
        }
        XCTAssertEqual(show(seasons: 3), "49m · 3 seasons")
        XCTAssertEqual(show(seasons: 1), "49m · 1 season")
        XCTAssertEqual(show(seasons: 0), "49m")
        XCTAssertEqual(show(seasons: 2, runtime: nil), "2 seasons")
        XCTAssertEqual(show(seasons: 0, runtime: nil), "")
    }

    func testSeasonIsDurationEpisodesAndYearWithFallbacks() {
        let show = item(Fixtures.item(10, "show", "Show", runtime: 30))
        let first = item(Fixtures.item(101, "episode", "A", parent: 11, season: 1, episode: 1, runtime: 28, year: 2015))
        let second = item(Fixtures.item(102, "episode", "B", parent: 11, season: 1, episode: 2))
        func season(_ json: String, with episodes: [Item], parent: Item? = show) -> String {
            let season = item(json)
            return Format.season(season, catalog([parent].compactMap { $0 } + [season] + episodes))
        }
        XCTAssertEqual(
            season(
                Fixtures.item(11, "season", "S1", parent: 10, season: 1, runtime: 45, year: 2014),
                with: [first, second]),
            "45m · 2 episodes · 2014")
        XCTAssertEqual(
            season(Fixtures.item(11, "season", "S1", parent: 10, season: 1), with: [first]),
            "30m · 1 episode · 2015", "the show's runtime and the first episode's year")
        XCTAssertEqual(
            season(Fixtures.item(11, "season", "S1", parent: 10, season: 1), with: [second], parent: nil), "1 episode")
        XCTAssertEqual(season(Fixtures.item(11, "season", "S1", parent: 10, season: 1), with: []), "30m")
    }

    func testEpisodeSaysWhenItAiredInContextAndItsShowAnywhereElse() {
        let show = item(Fixtures.item(10, "show", "Silicon Valley"))
        let season = item(Fixtures.item(11, "season", "Season 3", parent: 10, season: 3))
        let episode = item(
            Fixtures.item(101, "episode", "Bachmanity Insanity", parent: 11, season: 3, episode: 6, runtime: 28),
            aired: "1999-10-01")
        let catalog = catalog([show, season, episode], watch: [Fixtures.watch(101, position: 600_000)])
        XCTAssertEqual(Format.episode(episode, catalog, inContext: true), "28m · Oct 1, 1999")
        XCTAssertEqual(Format.episode(episode, catalog, inContext: false), "28m · Silicon Valley")
        XCTAssertEqual(
            Format.episode(episode, catalog, inContext: true, left: "18m left"), "28m · Oct 1, 1999 · 18m left")
        XCTAssertEqual(Format.subline(episode, catalog), "28m · Silicon Valley · 18m left")
        let orphan = item(Fixtures.item(102, "episode", "Orphan", season: 1, episode: 1))
        XCTAssertEqual(Format.episode(orphan, self.catalog([orphan]), inContext: false), "")
        XCTAssertEqual(Format.episode(orphan, self.catalog([orphan]), inContext: true), "")
        var named = orphan
        named.showTitle = "Silicon Valley"
        named.metadata?.runtimeMinutes = 28
        XCTAssertEqual(
            Format.episode(named, self.catalog([named]), inContext: false), "28m · Silicon Valley",
            "a show the catalog lacks is named by the API's showTitle")
        XCTAssertEqual(Format.episode(named, self.catalog([named]), inContext: true), "28m", "no air date known")
    }

    func testSublineDispatchesOnKind() {
        let movie = item(Fixtures.item(1, "movie", "Dune", runtime: 166, year: 2024))
        let show = item(Fixtures.item(10, "show", "Show", runtime: 49))
        let season = item(Fixtures.item(11, "season", "S1", parent: 10, season: 1))
        let catalog = catalog([movie, show, season])
        XCTAssertEqual(Format.subline(movie, catalog), "2h 46m · 2024")
        XCTAssertEqual(Format.subline(show, catalog), "49m · 1 season")
        XCTAssertEqual(Format.subline(season, catalog), "49m")
    }

    func testVideoIsDurationRelativeDateAndChannel() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-11-14T18:00:00Z")!
        let video: YouTubeVideo = Fixtures.decode(
            Fixtures.video(70, "x", published: "2026-11-13", durationMs: 1_092_000))
        XCTAssertEqual(
            Format.video(video, now: now, calendar: calendar), "18m 12s · yesterday · Workbench Weekly")
        XCTAssertEqual(Format.video(video, inChannel: true, now: now, calendar: calendar), "18m 12s · yesterday")
        let undated: YouTubeVideo = Fixtures.decode(Fixtures.video(71, "y", published: "garbage", durationMs: 0))
        XCTAssertEqual(Format.video(undated, now: now, calendar: calendar), "Workbench Weekly")
    }
}
