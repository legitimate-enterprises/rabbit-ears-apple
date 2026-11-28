import XCTest

@testable import RabbitEarsKit

final class StatusMarkTests: XCTestCase {
    func testEverySubsetComesOutwardFromTheCornerInTheFixedOrderWithNoGaps() {
        let order: [StatusMark] = [.downloaded, .shared, .smart, .handOrdered]
        for subset in 0..<16 {
            let applies = order.indices.map { subset & (1 << $0) != 0 }
            let marks = StatusMark.outward(
                downloaded: applies[0], shared: applies[1], smart: applies[2], handOrdered: applies[3])
            XCTAssertEqual(marks, order.enumerated().filter { applies[$0.offset] }.map(\.element), "\(applies)")
        }
        XCTAssertEqual(
            StatusMark.outward(downloaded: true, shared: true, smart: true).map(\.label),
            ["Downloaded", "Shared", "Smart"])
    }
}
