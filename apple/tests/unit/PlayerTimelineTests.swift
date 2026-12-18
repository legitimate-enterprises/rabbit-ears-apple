import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class PlayerTimelineTests: XCTestCase {
    private func item(editions: [String]? = nil) -> Item {
        var json = Fixtures.item(20, "movie", "Dune", runtime: 166)
        if let editions { json = String(json.dropLast()) + #","editions":[\#(editions.joined(separator: ","))]}"# }
        return Fixtures.decode(json, as: Item.self)
    }

    private func catalog(_ item: Item, watch: [String]) -> Catalog {
        Catalog(items: [item], watch: watch.map { Fixtures.decode($0, as: Components.Schemas.WatchState.self) })
    }

    func testAnAskedPositionWinsOverTheSavedOne() {
        let item = item()
        let catalog = catalog(item, watch: [Fixtures.watch(20, position: 600_000, edition: UID.n(1))])
        XCTAssertEqual(catalog.expectedTimeline(PlayRequest(item: item, positionMs: 0))?.positionMs, 0)
        XCTAssertEqual(catalog.expectedTimeline(PlayRequest(item: item, positionMs: 90_000))?.positionMs, 90_000)
    }

    func testTheSavedPositionStandsOnlyForItsOwnEdition() {
        let editions = [
            Fixtures.edition(1, "Theatrical", isDefault: true, runtimeMs: 9_960_000),
            Fixtures.edition(2, "Extended", runtimeMs: 11_000_000),
        ]
        let item = item(editions: editions)
        let catalog = catalog(item, watch: [Fixtures.watch(20, position: 600_000, edition: UID.n(2))])
        XCTAssertEqual(
            catalog.expectedTimeline(PlayRequest(item: item, editionId: UID.n(2))),
            PlayerTimeline(positionMs: 600_000, durationMs: 11_000_000))
        XCTAssertEqual(
            catalog.expectedTimeline(PlayRequest(item: item, editionId: UID.n(1))),
            PlayerTimeline(positionMs: 0, durationMs: 9_960_000))
        // No edition named plays the default.
        XCTAssertEqual(
            catalog.expectedTimeline(PlayRequest(item: item)),
            PlayerTimeline(positionMs: 0, durationMs: 9_960_000))
    }

    func testWithEditionsUnreadAnySavedPositionCountsAndTheRuntimeStandsIn() {
        let item = item()
        let catalog = catalog(item, watch: [Fixtures.watch(20, position: 600_000, edition: UID.n(1))])
        XCTAssertEqual(
            catalog.expectedTimeline(PlayRequest(item: item)),
            PlayerTimeline(positionMs: 600_000, durationMs: 166 * 60_000))
        XCTAssertEqual(
            Catalog(items: [item], watch: []).expectedTimeline(PlayRequest(item: item))?.positionMs, 0)
    }

    func testWatchTogetherIsNotGuessed() {
        let item = item()
        let catalog = catalog(item, watch: [Fixtures.watch(20, position: 600_000, edition: UID.n(1))])
        let client = ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: RoutingTransport())
        let together = WatchTogetherModel(client: client, profileId: 1, itemId: 20)
        XCTAssertNil(catalog.expectedTimeline(PlayRequest(item: item, together: together)))
    }
}
