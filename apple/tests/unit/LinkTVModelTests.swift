import Foundation
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Link a TV, as the web's /link: the code a TV shows, the device behind
/// it, then Link this TV or Cancel.
@MainActor
final class LinkTVModelTests: XCTestCase {
    let transport = RoutingTransport()
    let asked = ISO8601DateFormatter().date(from: "2026-12-03T10:00:00Z")!

    private func model() -> LinkTVModel {
        LinkTVModel(client: ServerEndpoint.default.client(token: "t", transport: transport))
    }

    private func preview(_ name: String = "Living Room TV", home: Bool = true) -> String {
        #"{"deviceName":"\#(name)","platform":"tvos","fromHomeNetwork":\#(home),"#
            + #""createdAt":"2026-12-03T10:00:00Z","modifiedAt":"2026-12-03T10:00:00Z","#
            + #""expiresAt":"2026-12-03T10:10:00Z"}"#
    }

    private func found(_ link: LinkTVModel) -> DeviceLinkPreview? {
        if case .found(let preview) = link.state { preview } else { nil }
    }

    func testTheCodeIsTypedAsTheTVShowsIt() {
        let link = model()
        link.enter("7kq4 mn")
        XCTAssertEqual(link.code, "7KQ4-MN")
        XCTAssertFalse(link.complete)
        link.enter("7kq4-mnp2x")
        XCTAssertEqual(link.code, "7KQ4-MNP2")
        XCTAssertTrue(link.complete)
    }

    func testAWholeCodeShowsTheDeviceBehindIt() async throws {
        transport.routes["GET /link/7KQ4-MNP2"] = (.ok, preview())
        let link = model()
        link.enter("7KQ4")
        await link.look()
        XCTAssertEqual(transport.sent.count, 0, "half a code is not asked about")
        link.enter("7KQ4MNP2")
        await link.look()
        let device = try XCTUnwrap(found(link))
        XCTAssertEqual(device.deviceName, "Living Room TV")
        XCTAssertEqual(device.platform.name, "Apple TV")
        XCTAssertEqual(LinkTVModel.asked(device, now: asked.addingTimeInterval(30)), "Asked to sign in a moment ago")
        XCTAssertEqual(LinkTVModel.asked(device, now: asked.addingTimeInterval(61)), "Asked to sign in 1 minute ago")
        XCTAssertEqual(
            LinkTVModel.asked(device, now: asked.addingTimeInterval(7200)), "Asked to sign in 2 hours ago")
        XCTAssertEqual(LinkTVModel.expires(device, now: asked.addingTimeInterval(61)), "The code expires in 9 minutes.")
        XCTAssertEqual(LinkTVModel.expires(device, now: asked.addingTimeInterval(600)), "The code has expired.")
        XCTAssertNil(link.warning)
        XCTAssertNil(link.error)
    }

    func testADeviceAskingFromOutsideTheHomeNetworkIsWarnedOf() async {
        transport.routes["GET /link/7KQ4-MNP2"] = (.ok, preview(home: false))
        let link = model()
        link.enter("7KQ4-MNP2")
        await link.look()
        XCTAssertEqual(
            link.warning,
            "This device asked from outside your home network. Link it only if it is a TV you are setting up "
                + "yourself right now.")
    }

    func testLinkingApprovesTheCode() async throws {
        transport.routes["GET /link/7KQ4-MNP2"] = (.ok, preview())
        transport.routes["POST /link/7KQ4-MNP2/approve"] = (
            .ok,
            #"{"id":"\#(UID.n(5))","code":"7KQ4-MNP2","deviceName":"Living Room TV","platform":"tvos","#
                + #""status":"approved","expiresAt":"2026-12-03T10:10:00Z","createdAt":"2026-12-03T10:00:00Z","#
                + #""modifiedAt":"2026-12-03T10:02:00Z"}"#
        )
        let link = model()
        link.enter("7KQ4-MNP2")
        await link.look()
        await link.decide(link: true, as: "Avery")
        XCTAssertEqual(
            link.state, .done(title: "TV linked", detail: "Living Room TV will sign in to Avery's household."))
        XCTAssertEqual(transport.paths(.post), ["/link/7KQ4-MNP2/approve"])
    }

    func testCancelDeniesTheCode() async throws {
        transport.routes["GET /link/7KQ4-MNP2"] = (.ok, preview())
        transport.routes["POST /link/7KQ4-MNP2/deny"] = (.noContent, "")
        let link = model()
        link.enter("7KQ4-MNP2")
        await link.look()
        await link.decide(link: false, as: "Avery")
        XCTAssertEqual(link.state, .done(title: "Not linked", detail: "Living Room TV was not signed in."))
        XCTAssertEqual(transport.paths(.post), ["/link/7KQ4-MNP2/deny"])
    }

    private func looked(answering status: HTTPResponse.Status, _ code: String) async -> LinkTVModel {
        transport.routes["GET /link/7KQ4-MNP2"] = (status, Fixtures.error(code))
        let link = model()
        link.enter("7KQ4-MNP2")
        await link.look()
        return link
    }

    func testTheServersRefusalsSayWhatToDo() async {
        let gone = await looked(answering: .notFound, "not_found")
        XCTAssertEqual(gone.state, .entering)
        XCTAssertEqual(
            gone.error,
            "That code is unknown, has expired or was already used. Check the code on the TV or ask it for a new one.")
        let busy = await looked(answering: .tooManyRequests, "too_many_requests")
        XCTAssertEqual(busy.error, "Too many tries. Wait a few minutes and try again.")
        let signedOut = await looked(answering: .unauthorized, "unauthorized")
        XCTAssertEqual(signedOut.error, "Signed out.")
        let other = await looked(answering: .forbidden, "forbidden")
        XCTAssertEqual(other.state, .needsAdult)
        XCTAssertEqual(
            LinkTVModel.needsAdult,
            "Only the adult who signed in on this device can link a TV. Switch to their profile first.")
    }

    func testARefusedDecisionLeavesTheDeviceToTryAgain() async throws {
        transport.routes["GET /link/7KQ4-MNP2"] = (.ok, preview())
        transport.routes["POST /link/7KQ4-MNP2/approve"] = (.tooManyRequests, Fixtures.error("too_many_requests"))
        let link = model()
        link.enter("7KQ4-MNP2")
        await link.look()
        await link.decide(link: true, as: "Avery")
        XCTAssertNotNil(found(link))
        XCTAssertEqual(link.error, "Too many tries. Wait a few minutes and try again.")
    }

    func testAnAnswerForACodeEditedSinceIsDropped() async {
        transport.routes["GET /link/7KQ4-MNP2"] = (.ok, preview())
        let link = model()
        link.enter("7KQ4-MNP2")
        transport.hold = { _ in await MainActor.run { link.enter("7KQ4-MNP") } }
        await link.look()
        XCTAssertEqual(link.state, .entering)
        XCTAssertEqual(link.code, "7KQ4-MNP")
    }
}
