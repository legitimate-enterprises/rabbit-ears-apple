import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class ItemMenuActionsTests: XCTestCase {
    func testAnAdultSaysWhomEveryTitleIsForASeasonAndEpisodeThroughTheirShow() {
        for kind in [ItemKind.movie, .show, .season, .episode] {
            XCTAssertTrue(ItemMenuActions(kind: kind, adult: true).kidsRules, "\(kind)")
        }
    }

    func testAnAdultAddsAnyKind() {
        XCTAssertTrue(ItemMenuActions(kind: .episode, adult: true).addTo)
    }

    func testOnlyATileOrRowMenuOffersAFavoriteSinceADetailHasItsStar() {
        for adult in [true, false] {
            XCTAssertTrue(ItemMenuActions(kind: .season, adult: adult, onTile: true).favorite)
            XCTAssertFalse(ItemMenuActions(kind: .season, adult: adult).favorite)
        }
    }

    func testAKidGetsNoRulesAndNoAdding() {
        for kind in [ItemKind.movie, .show, .season, .episode] {
            let actions = ItemMenuActions(kind: kind, adult: false)
            XCTAssertEqual([actions.kidsRules, actions.addTo], [false, false], "\(kind)")
        }
    }
}
