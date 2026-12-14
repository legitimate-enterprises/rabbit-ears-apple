import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class DetailStandardTests: XCTestCase {
    private func item(_ json: String) -> Item { Fixtures.decode(json, as: Item.self) }

    private func catalog(_ items: [String], watch: [String] = []) -> Catalog {
        Catalog(
            items: items.map(item), watch: watch.map { Fixtures.decode($0, as: Components.Schemas.WatchState.self) })
    }

    /// Show 10 (rated TV-MA) holds season 11 with episodes 101 and 102, and season 12 with episode 201.
    private func show(_ watch: [String] = []) -> Catalog {
        catalog(
            [
                Fixtures.item(
                    10, "show", "Silicon Valley", runtime: 28, rating: "TV-MA", year: 2014, genres: [(1, "Comedy")]),
                Fixtures.item(11, "season", "S1", parent: 10, season: 1, year: 2014),
                Fixtures.item(12, "season", "S2", parent: 10, season: 2),
                Fixtures.item(101, "episode", "Minimum Viable Product", parent: 11, season: 1, episode: 1, runtime: 28),
                Fixtures.item(102, "episode", "The Cap Table", parent: 11, season: 1, episode: 2, runtime: 28),
                Fixtures.item(201, "episode", "Sand Hill Shuffle", parent: 12, season: 2, episode: 1, runtime: 28),
            ], watch: watch)
    }

    func testMovieAndShowTitleLinesCarryTheYearAndRating() {
        let movie = catalog([
            Fixtures.item(
                1, "movie", "Dune", runtime: 166, rating: "PG-13", year: 2024, genres: [(1, "Sci-Fi"), (2, "Drama")])
        ])
        XCTAssertEqual(
            movie.heading(movie.item(1)!),
            DetailHeading(eyebrow: [], title: "Dune (2024)", rating: "PG-13", facts: "2h 46m · Sci-Fi, Drama"))
        let catalog = show()
        XCTAssertEqual(
            catalog.heading(catalog.item(10)!),
            DetailHeading(
                eyebrow: [], title: "Silicon Valley (2014)", rating: "TV-MA", facts: "28m · 2 seasons · Comedy"))
    }

    func testSeasonNamesItsShowAboveAndTakesTheShowsRating() {
        let catalog = show()
        let heading = catalog.heading(catalog.item(11)!)
        XCTAssertEqual(heading.eyebrow, [.init(text: "Silicon Valley", itemId: 10)])
        XCTAssertEqual(heading.title, "Season 1 (2014)")
        XCTAssertEqual(heading.rating, "TV-MA")
        XCTAssertEqual(heading.facts, "28m · 2 episodes")
        XCTAssertEqual(
            catalog.heading(catalog.item(12)!).title, "Season 2", "no year of its own or its first episode’s")
    }

    func testEpisodeNamesShowAndSeasonAboveWithNoYear() {
        let catalog = catalog(
            [
                Fixtures.item(10, "show", "Silicon Valley", rating: "TV-MA", year: 2014),
                Fixtures.item(11, "season", "S1", parent: 10, season: 1),
                Fixtures.item(101, "episode", "Minimum Viable Product", parent: 11, season: 1, episode: 1, runtime: 28),
            ])
        var episode = catalog.item(101)!
        episode.metadata?.releaseDate = "2014-04-06"
        let heading = catalog.heading(episode)
        XCTAssertEqual(
            heading.eyebrow, [.init(text: "Silicon Valley", itemId: 10), .init(text: "Season 1", itemId: 11)])
        XCTAssertEqual(heading.title, "1. Minimum Viable Product")
        XCTAssertEqual(heading.rating, "TV-MA")
        XCTAssertEqual(heading.facts, "28m · Apr 6, 2014")
    }

    func testMissingPartsLeaveNoBadgeNoYearAndNoDanglingSeparator() {
        let catalog = catalog([Fixtures.item(1, "movie", "Dune")])
        XCTAssertEqual(
            catalog.heading(catalog.item(1)!), DetailHeading(eyebrow: [], title: "Dune", rating: nil, facts: ""))
    }

    func testPlayTargetStartsAtTheFirstEpisodeWhenNothingIsWatched() {
        let action = show().playAction(for: 10)
        XCTAssertEqual(action?.target.id, 101)
        XCTAssertEqual(action?.label, "Play S1E1")
        XCTAssertEqual(action?.resumes, false)
    }

    func testPlayTargetResumesTheEpisodeInProgress() {
        let action = show([Fixtures.watch(102, position: 60_000)]).playAction(for: 10)
        XCTAssertEqual(action?.target.id, 102)
        XCTAssertEqual(action?.label, "Resume S1E2")
        XCTAssertEqual(action?.resumes, true)
    }

    func testPlayTargetIsTheNextUnwatchedAfterTheLastWatched() {
        let watch = [Fixtures.watch(101, watched: true, played: "2026-02-01T00:00:00Z")]
        let catalog = show(watch)
        XCTAssertEqual(catalog.playAction(for: 10)?.label, "Play S1E2")
        XCTAssertEqual(catalog.playAction(for: 12)?.label, "Play S2E1", "a season’s own scope")
        let both = show(watch + [Fixtures.watch(102, watched: true, played: "2026-02-02T00:00:00Z")])
        XCTAssertEqual(both.playAction(for: 10)?.label, "Play S2E1", "the next season’s first")
    }

    func testPlayTargetStartsOverWhenEveryEpisodeInScopeIsWatched() {
        let watch = [101, 102, 201].map {
            Fixtures.watch(UID.n($0), watched: true, played: "2026-02-0\($0 % 9 + 1)T00:00:00Z")
        }
        let catalog = show(watch)
        XCTAssertEqual(catalog.playAction(for: 10)?.label, "Play S1E1")
        XCTAssertEqual(catalog.playAction(for: 12)?.label, "Play S2E1")
        XCTAssertEqual(catalog.playAction(for: 12)?.resumes, false)
    }

    /// Overrides the 16:9 width `file` gives a height.
    private var width: Int?

    private func file(height: Int?, hdr: String? = nil, audio: String = "", subtitles: [String] = []) -> MediaSummary {
        var tracks: [String] = []
        if let height {
            let width = width ?? height * 16 / 9
            tracks.append(
                #"{"id":"\#(UID.n(1))","streamIndex":0,"kind":"video","codec":"hevc","width":\#(width),"#
                    + #""height":\#(height),"isDefault":true,"isForced":false"#
                    + (hdr.map { #","hdrFormat":"\#($0)""# } ?? "") + "}")
        }
        if !audio.isEmpty { tracks.append(audio) }
        for (index, language) in subtitles.enumerated() {
            tracks.append(
                #"{"id":"\#(UID.n(10 + index))","streamIndex":\#(10 + index),"kind":"subtitle","codec":"subrip","#
                    + #""language":"\#(language)","isDefault":false,"isForced":false}"#)
        }
        return MediaSummary(
            Fixtures.decode(
                #"{"id":"\#(UID.n(5))","itemId":"\#(UID.n(20))","path":"/m/a.mkv","sizeBytes":1,"#
                    + #""fileModifiedAt":"2026-01-01T00:00:00Z","createdAt":"2026-01-01T00:00:00Z","#
                    + #""modifiedAt":"2026-01-01T00:00:00Z","container":"mkv","chapters":[],"#
                    + #""tracks":[\#(tracks.joined(separator: ","))]}"#,
                as: Components.Schemas.MediaFile.self))
    }

    private func audio(profile: String? = nil, channels: Int = 6) -> String {
        #"{"id":"\#(UID.n(2))","streamIndex":1,"kind":"audio","codec":"eac3","language":"eng","channels":\#(channels),"#
            + #""isDefault":true,"isForced":false"# + (profile.map { #","profile":"\#($0)""# } ?? "") + "}"
    }

    func testFormatLineNamesResolutionByHeight() {
        for (height, name) in [
            (2160, "4K"), (2000, "4K"), (1080, "1080p"), (1000, "1080p"), (800, "720p"), (700, "720p"), (576, "SD"),
        ] {
            XCTAssertEqual(file(height: height).formatLine, [FormatPart(symbol: "display", text: name)], "\(height)")
        }
    }

    func testFormatLineCountsWidthToo() {
        width = 1920
        XCTAssertEqual(file(height: 804).formatLine.map(\.text), ["1080p"])
    }

    func testFormatLineHasEachPartInOrderWithGenericSymbols() {
        let line = file(
            height: 2160, hdr: "dolby_vision", audio: audio(profile: "Dolby Atmos"), subtitles: ["eng", "spa", "eng"]
        )
        .formatLine
        XCTAssertEqual(
            line,
            [
                FormatPart(symbol: "display", text: "4K"), FormatPart(symbol: "sun.max", text: "Dolby Vision"),
                FormatPart(symbol: "speaker.wave.2", text: "English · 5.1 · Atmos"),
                FormatPart(symbol: "captions.bubble", text: "English, Spanish"),
            ])
        XCTAssertEqual(file(height: 1080, hdr: "hdr10plus").formatLine.map(\.text), ["1080p", "HDR10+"])
        XCTAssertEqual(file(height: 1080, hdr: "hlg").formatLine.map(\.text), ["1080p", "HLG"])
    }

    func testFormatLineDropsMissingParts() {
        XCTAssertEqual(file(height: nil, audio: audio(channels: 2)).formatLine.map(\.text), ["English · Stereo"])
        XCTAssertEqual(file(height: 1080, subtitles: ["fra"]).formatLine.map(\.text), ["1080p", "French"])
        XCTAssertTrue(file(height: nil).formatLine.isEmpty)
    }

    func testCrewKeepsServerOrderAndMergesAPersonsJobsAtTheirFirstCredit() {
        let credits = Fixtures.decode(
            #"{"cast":[],"crew":[{"personId":"\#(UID.n(1))","name":"Ann","job":"Writer"},"#
                + #"{"personId":"\#(UID.n(2))","name":"Bo","job":"Director","headshotUrl":"/h/bo"},"#
                + #"{"personId":"\#(UID.n(1))","name":"Ann","job":"Director"},"#
                + #"{"personId":"\#(UID.n(1))","name":"Ann","job":"Writer"},{"personId":"\#(UID.n(3))","name":"Cy"}]}"#,
            as: Credits.self)
        XCTAssertEqual(credits.crewPeople.map(\.name), ["Ann", "Bo", "Cy"])
        XCTAssertEqual(credits.crewPeople.map(\.job), ["Writer, Director", "Director", nil])
        XCTAssertEqual(credits.crewPeople[1].headshotUrl, "/h/bo")
        XCTAssertTrue(Fixtures.decode(#"{"cast":[],"crew":[]}"#, as: Credits.self).crewPeople.isEmpty)
    }
}
