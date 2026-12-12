import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// SyncEndToEndTests of Home, the server's rows under this device's watch states.
extension SyncEndToEndTests {
    func testHomeIsTheServersAnswerUnderTheReplicasWatchStates() async throws {
        let device = try device()
        try await device.engine.catchUp()
        let endpoint = ServerEndpoint(baseURL: server.url)
        // A station's live position is each answer's own instant's, and an occasion's phrase each answer's pick.
        let settled = { (rows: [HomeRow]) in
            rows.map { row in
                var row = row
                row.occasion?.headline = nil
                row.entries = row.entries.map { entry in
                    var entry = entry
                    entry.station?.onAir.positionMs = nil
                    return entry
                }
                return row
            }
        }
        func homes(_ profile: SyncServer.Profile) async throws -> (HomeModel, [HomeRow]) {
            let home = HomeModel()
            await home.load(
                CatalogModel(
                    client: profile.rest, replica: device.replica, queue: device.queue, profileId: profile.id),
                server: endpoint)
            let theirs = try await profile.rest.getHomeV3(
                path: .init(profileId: profile.id), query: .init(date: OccasionsModel.day(Date(), in: .current))
            ).ok.body.json.rows
            return (home, theirs)
        }
        for profile in server.profiles where !profile.hiding {
            let (home, theirs) = try await homes(profile)
            XCTAssertTrue(home.loaded, profile.name)
            Parity.list(settled(home.rows), settled(theirs), "\(profile.name): Home")
            if profile.adult {
                XCTAssertTrue(home.rows.contains { $0.kind == .onNow }, "a continuous station is on now")
            }
        }

        // A position put here and not yet sent shows over the server's.
        let sam = try server.profile("Sam")
        let golden = try server.movie("Golden Hour")
        try await device.queue.putWatchState(false, positionMs: 90_000, item: golden, as: sam.id)
        let (home, theirs) = try await homes(sam)
        let resuming = { (rows: [HomeRow]) in
            rows.first { $0.kind == .continueWatching }?.entries.first { $0.item?.id == golden }?.watchState?.positionMs
        }
        XCTAssertEqual(resuming(theirs), 20_000)
        XCTAssertEqual(resuming(home.rows), 90_000)
    }
}
