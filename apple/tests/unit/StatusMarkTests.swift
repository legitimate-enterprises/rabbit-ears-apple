import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class StatusMarkTests: XCTestCase {
    func testEverySubsetComesOutwardFromTheCornerInTheFixedOrderWithNoGaps() {
        let order: [StatusMark] = [.downloaded, .shared, .smart]
        for subset in 0..<8 {
            let applies = order.indices.map { subset & (1 << $0) != 0 }
            let marks = StatusMark.outward(downloaded: applies[0], shared: applies[1], smart: applies[2])
            XCTAssertEqual(marks, order.enumerated().filter { applies[$0.offset] }.map(\.element), "\(applies)")
        }
        XCTAssertEqual(
            StatusMark.outward(downloaded: true, shared: true, smart: true).map(\.label),
            ["Downloaded", "Shared", "Smart Playlist"])
    }

    func testADownloadIsNamedByItsResolutionWhenItHasOne() {
        XCTAssertEqual(StatusMark.downloaded.label(resolution: "1080p"), "Downloaded (1080p)")
        XCTAssertEqual(StatusMark.downloaded.label(resolution: nil), "Downloaded")
        XCTAssertEqual(StatusMark.shared.label(resolution: "1080p"), "Shared")
        XCTAssertEqual(DownloadQuality._720p.resolution, "720p")
        XCTAssertNil(DownloadQuality.original.resolution)
        XCTAssertNil(DownloadQuality.aac256.resolution)
    }
}
