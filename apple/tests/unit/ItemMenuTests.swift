import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class ItemMenuActionsTests: XCTestCase {
    func testAnAdultRulesAMovieAndAShowOnly() {
        for kind in [ItemKind.movie, .show] {
            XCTAssertTrue(ItemMenuActions(kind: kind, adult: true).kidsRules, "\(kind)")
        }
        for kind in [ItemKind.season, .episode] {
            XCTAssertFalse(ItemMenuActions(kind: kind, adult: true).kidsRules, "\(kind) follows its show")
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
