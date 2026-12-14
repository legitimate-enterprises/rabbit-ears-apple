import XCTest

@testable import RabbitEarsKit

final class SongTimeTests: XCTestCase {
    func testAPositionPastTheEndStopsAtTheEnd() {
        let time = SongTime(position: 250, duration: 200)
        XCTAssertEqual(time.position, 200)
        XCTAssertEqual(time.fraction, 1)
        XCTAssertEqual(time.left, "-0:00")
    }

    func testAnUnknownLengthShowsNoProgress() {
        let time = SongTime(position: 30, duration: 0)
        XCTAssertEqual(time.position, 30)
        XCTAssertEqual(time.fraction, 0)
    }

    func testPartWayShowsWhatIsLeft() {
        let time = SongTime(position: 50, duration: 200)
        XCTAssertEqual(time.fraction, 0.25)
        XCTAssertEqual(time.left, "-2:30")
    }
}
