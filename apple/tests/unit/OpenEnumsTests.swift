import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Through the generated client, a value the spec does not list decodes to its enum's `unknown`
/// instead of failing the response; known values encode as they always have.
final class OpenEnumsTests: XCTestCase {
    private func client(_ body: String) -> (Client, RecordingTransport) {
        let transport = RecordingTransport(body: body)
        return (ServerEndpoint.default.client(token: "tok", transport: transport), transport)
    }

    func testAnUnknownPlatformDecodes() async throws {
        let (client, _) = client(Fixtures.me.replacing(#""platform":"macos""#, with: #""platform":"visionos""#))
        let me = try await client.getMe().ok.body.json
        XCTAssertEqual(me.device.platform.rawValue, "visionos")
        XCTAssertNil(Components.Schemas.Platform(rawValue: "visionos"), "only the cases it lists")
        XCTAssertEqual(me.account.name, "Avery", "the rest of the response stands")
    }

    func testAnUnknownVerdictAndHdrFormatDecode() async throws {
        let stream = Fixtures.stream(verdict: "remote_render").replacing(
            #""hdrFormat":"hdr10""#, with: #""hdrFormat":"hdr10_plus""#)
        let (client, _) = client(Fixtures.update("continue", stream))
        let route = Components.Schemas.AudioRouteCapabilities(channels: 2, passthroughCodecs: [])
        let update = try await client.updatePlaybackAudioRoute(path: .init(sessionId: 7), body: .json(route)).ok
            .body.json
        XCTAssertEqual(update.stream.entry.verdict.rawValue, "remote_render")
        XCTAssertEqual(update.stream.negotiated.verdict.rawValue, "remote_render")
        XCTAssertEqual(update.stream.negotiated.hdrFormat?.rawValue, "hdr10_plus")
        XCTAssertEqual(update.stream.rungs.map(\.verdict.rawValue), ["direct_play", "video_transcode"])
    }

    func testAnUnknownStationVisibilityAndTimingDecode() async throws {
        let station = Fixtures.station(5, "The Big Screen", visibility: "friends").replacing(
            #""timing":"hour""#, with: #""timing":"quarter_hour""#)
        let (client, _) = client(station)
        let decoded = try await client.getStation(path: .init(stationId: 5)).ok.body.json
        XCTAssertEqual(decoded.visibility.rawValue, "friends")
        XCTAssertEqual(decoded.timing.rawValue, "quarter_hour")
        XCTAssertEqual(decoded.name, "The Big Screen")
    }

    func testAnUnknownLibraryKindDecodes() async throws {
        let (client, _) = client(
            #"{"items":[{"id":"\#(UID.n(1))","name":"Books","kind":"audiobooks","scanHour":3,"watchFiles":true,"#
                + #""folders":[],"#
                + #""stats":{"movies":0,"shows":0,"seasons":0,"episodes":0,"files":0,"bytes":0,"unmatched":0},"#
                + #""createdAt":"2026-01-01T00:00:00Z","modifiedAt":"2026-01-01T00:00:00Z"}]}"#)
        let page = try await client.listLibraries(query: .init(limit: 1)).ok.body.json
        XCTAssertEqual(page.items.map(\.kind.rawValue), ["audiobooks"])
    }

    func testAnUnknownValueIsNeverSent() async throws {
        let (client, transport) = client(Fixtures.station(5, "Late"))
        let input = Components.Schemas.StationInput(
            name: "Late", order: .random, visibility: .household, timing: .unknown("quarter_hour"), days: [],
            times: [], kind: .tv)
        do {
            _ = try await client.replaceStation(path: .init(stationId: 5), body: .json(input))
            XCTFail("sent a timing it does not know")
        } catch {}
        XCTAssertTrue(transport.requests.isEmpty)
    }

    /// Only text read through `init(serverValue:)` becomes a listed case; an `unknown` that happens to
    /// carry a listed value stays unknown, so it is never sent as that value.
    func testAnUnknownCarryingAListedValueIsStillUnknown() {
        let built = PlaylistKind.unknown("music")
        XCTAssertFalse(built.isKnown)
        XCTAssertThrowsError(try JSONEncoder().encode([built]))
        XCTAssertEqual(PlaylistKind(serverValue: "music"), .music)
        XCTAssertTrue(PlaylistKind.music.isKnown)
    }

    /// What this device keeps for itself holds the server's text, which no request may carry.
    func testWhatThisDeviceKeepsHoldsAnUnknownValue() async throws {
        let (client, _) = client(Fixtures.me.replacing(#""platform":"macos""#, with: #""platform":"visionos""#))
        let me = try await client.getMe().ok.body.json
        let kept = try DownloadStore.decoder.decode(Components.Schemas.Me.self, from: DownloadStore.encoder.encode(me))
        XCTAssertEqual(kept.device.platform.rawValue, "visionos")
        XCTAssertThrowsError(try JSONEncoder().encode(me))
    }

    /// The body and query the client sent for these known values before any enum was open.
    func testKnownValuesEncodeAsBefore() async throws {
        let (client, transport) = client(Fixtures.station(5, "Late"))
        let input = Components.Schemas.StationInput(
            name: "Late", order: .random, visibility: .household, timing: .halfHour, days: [.monday, .friday],
            times: [], kind: .tv)
        _ = try await client.replaceStation(path: .init(stationId: 5), body: .json(input))
        _ = try? await client.listItems(query: .init(kind: .movie, resolution: .uhd, sort: .added))
        XCTAssertEqual(
            transport.requests.first?.body,
            """
            {
              "days" : [
                "monday",
                "friday"
              ],
              "kind" : "tv",
              "name" : "Late",
              "order" : "random",
              "times" : [

              ],
              "timing" : "half_hour",
              "visibility" : "household"
            }
            """)
        XCTAssertEqual(transport.requests.last?.request.path, "/items?kind=movie&resolution=uhd&sort=added")
    }
}
