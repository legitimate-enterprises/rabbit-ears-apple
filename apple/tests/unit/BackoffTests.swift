import XCTest

@testable import RabbitEarsKit

final class BackoffTests: XCTestCase {
    func testWaitsDoubleToThirtySecondsAndStartOverAfterASuccess() {
        var backoff = Backoff()
        let waits = (0..<7).map { _ in backoff.failed() }
        XCTAssertEqual(waits, [1, 2, 4, 8, 16, 30, 30].map { Duration.seconds($0) })
        backoff.succeeded()
        XCTAssertEqual(backoff.failed(), .seconds(1))
    }
}
