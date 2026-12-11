import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Where Home's Continue watching hero sends Details.
final class HomeHeroTests: XCTestCase {
    func testDetailsOpensTheEntryItselfAnEpisodeRatherThanItsShow() {
        let episode = Fixtures.decode(
            Fixtures.item(32, "episode", "Good News About Hell", parent: 31, season: 1, episode: 1), as: Item.self)
        XCTAssertEqual(Route(details: .item(episode)), .item(32))
        let movie = Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self)
        XCTAssertEqual(Route(details: .item(movie)), .item(20))
        let video: YouTubeVideo = Fixtures.decode(Fixtures.video(70, "The dishwasher video"))
        XCTAssertEqual(Route(details: .video(video)), .video(70))
    }
}
