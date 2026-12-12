import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A video follows whom its channel is for, which the video's details show and set.
@MainActor
final class YouTubeAudienceTests: XCTestCase {
    func testAVideoIsForWhomItsChannelIsAndAnUnmarkedChannelIsForAdults() async throws {
        let fixture = ReplicaFixture()
        defer { fixture.remove() }
        let replica = try fixture.v1 { db in
            try db.preferLocal()
            try db.account(1, "Avery")
            try db.library(4, "youtube")
            try db.channel(60, "Workbench Weekly", audience: .everyone)
            try db.channel(61, "Clockwork Corner", audience: .kids)
            try db.channel(62, "Mixtapes")
            try db.video(70, "Bench", channel: 60)
            try db.video(71, "Gears", channel: 61)
            try db.video(72, "Side A", channel: 62)
        }
        let client = ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: RoutingTransport())
        let model = YouTubeModel(
            client: client, replica: replica, queue: ActionQueue(replica: replica, client: client), profileId: 1)
        var audiences: [Audience] = []
        for id in [70, 71, 72] { audiences.append(try await model.video(.n(id)).channelAudience) }
        XCTAssertEqual(audiences, [.everyone, .kids, .adults])
    }
}
