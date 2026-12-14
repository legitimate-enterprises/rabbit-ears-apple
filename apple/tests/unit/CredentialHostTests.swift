import Foundation
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Addresses a server might send that leave its scheme, host and port, or name a user.
enum Foreign {
    static func prefixes(_ host: String) -> [String] {
        [
            "https://evil.test", "//evil.test", "http://\(host)", "https://\(host):8443", "https://\(host).evil.test",
            "https://\(host)@evil.test", "//\(host)@evil.test", "https://user:pass@\(host)",
        ]
    }

    /// The harness server's answers, each download's subtitles at `prefix`.
    static func subtitles(
        at prefix: String, from server: FakeDownloadServer
    ) -> (RoutingTransport.Sent) -> (HTTPResponse.Status, String)? {
        { sent in
            server.answer(sent).map {
                ($0.0, $0.1.replacing(#/"url":"[^"]*\.vtt"/#, with: #""url":"\#(prefix)/s.vtt""#))
            }
        }
    }

    static func atServer(_ url: URL?, _ host: String) -> Bool {
        url?.scheme == "https" && url?.host() == host && url?.port == nil && url?.user() == nil
            && url?.password() == nil
    }
}

@MainActor
final class CredentialHostTests: XCTestCase {
    static let server = ServerEndpoint(baseURL: URL(string: "https://rabbit.example.com")!)

    func testADownloadsSubtitleOffTheServerIsNeverFetched() async throws {
        for prefix in Foreign.prefixes("rabbit.example.com") {
            let harness = DownloadHarness(endpoint: Self.server)
            harness.transport.respond = Foreign.subtitles(at: prefix, from: harness.server)
            harness.resolves["item/\(UID.n(5))"] = [Fixtures.downloadTitle(5, "movie")]
            try await harness.download(.title(5))

            let urls = harness.downloader.requests.map(\.url)
            XCTAssertEqual(urls.count, 1, prefix)
            XCTAssertTrue(urls.allSatisfy { Foreign.atServer($0, "rabbit.example.com") }, prefix)
            XCTAssertEqual(harness.store.titles[5]?.state, .onDevice, prefix)
            XCTAssertEqual(harness.store.titles[5]?.subtitles, [], prefix)
        }
    }

    func testTheTokenGoesOnlyToTheServersSchemeHostAndPort() async throws {
        let transport = RoutingTransport()
        let bearer = Self.server.bearer("tok-1")
        _ = try? await Client.connect(to: Self.server.baseURL, token: nil, transport: transport, middlewares: [bearer])
            .getHealth()
        XCTAssertEqual(transport.sent.map(\.authorization), ["Bearer tok-1"])

        for prefix in Foreign.prefixes("rabbit.example.com") where !prefix.hasPrefix("//") {
            let base = try XCTUnwrap(URL(string: prefix))
            _ = try? await Client.connect(to: base, token: nil, transport: transport, middlewares: [bearer])
                .getHealth()
            XCTAssertNil(bearer.authorized(URLRequest(url: base.appending(path: "f"))), prefix)
        }
        XCTAssertEqual(transport.sent.count, 1, "nothing is sent anywhere else")
    }

    func testArtOffTheServerIsNotAsked() async {
        let transport = RoutingTransport()
        let store = ArtworkStore(client: Self.server.client(token: "tok-1", transport: transport))
        for prefix in Foreign.prefixes("rabbit.example.com") {
            _ = await store.data(imageUrl: "\(prefix)/api/v2/artwork/w500/a.jpg")
        }
        XCTAssertEqual(transport.sent.count, 0)
        _ = await store.data(imageUrl: "/api/v2/artwork/w500/a.jpg")
        XCTAssertEqual(transport.sent.count, 1)
    }

    func testOnlyServerRelativePathsAndFilesOnTheDeviceResolve() {
        for prefix in Foreign.prefixes("rabbit.example.com") {
            XCTAssertTrue(Foreign.atServer(Self.server.resolve("\(prefix)/s"), "rabbit.example.com"), prefix)
            XCTAssertTrue(Foreign.atServer(Self.server.resolveStream("\(prefix)/s"), "rabbit.example.com"), prefix)
            XCTAssertNil(Self.server.resolveAPI("\(prefix)/s"), prefix)
        }
        XCTAssertEqual(Self.server.resolveAPI("/s?wait=1")?.absoluteString, "https://rabbit.example.com/s?wait=1")
        XCTAssertEqual(Self.server.resolveStream("file:///kept/5.mp4").absoluteString, "file:///kept/5.mp4")
        XCTAssertEqual(Self.server.resolve("file:///kept/5-4.vtt").absoluteString, "file:///kept/5-4.vtt")
        XCTAssertNil(Self.server.resolveAPI("file:///kept/5.mp4"))
    }

    /// URLSession, as both of this client's sessions are configured, drops
    /// Authorization when it follows a redirect to another origin.
    func testARedirectToAnotherOriginCarriesNoToken() async throws {
        let target = try FiveByteServer()
        defer { target.stop() }
        let landing = try await target.start()
        let redirect = "HTTP/1.1 302 Found\r\nLocation: \(landing)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        let origin = try FiveByteServer(answers: ["/api/v2/health": redirect, "/file": redirect])
        defer { origin.stop() }
        let file = try await origin.start()
        let endpoint = ServerEndpoint(baseURL: file.deletingLastPathComponent())

        _ = try? await endpoint.client(token: "tok-1").getHealth()
        let folder = FileManager.default.temporaryDirectory.appending(path: "redirect \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let request = try XCTUnwrap(endpoint.bearer("tok-1").authorized(URLRequest(url: file)))
        try await URLSessionDownloader().fetch(request, to: folder.appending(path: "5.mp4"), resumeData: nil) { _ in }

        XCTAssertEqual(origin.received.filter { $0.contains("Bearer tok-1") }.count, 2)
        XCTAssertEqual(target.requests, 2, "both redirects were followed")
        XCTAssertFalse(target.received.contains { $0.lowercased().contains("authorization") })
    }
}

extension PlayerModelTests {
    func testAStreamOrSidecarOffTheServerIsNeverLoaded() async throws {
        for prefix in Foreign.prefixes("192.168.1.9") {
            try serveSubtitles()
            output = FakeOutput()
            transport.routes["POST /playback/sessions"] = (
                .created,
                Fixtures.stream(
                    url: "\(prefix)/s.m3u8",
                    sidecars: #"{"trackId":"\#(UID.n(4))","language":"eng","format":"webvtt","forced":true,"#
                        + #""url":"\#(prefix)/4.vtt"}"#)
            )
            let model = PlayerModel(
                client: server.client(token: "t", transport: transport), replica: replica, endpoint: server,
                profileId: 2, item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self), output: output,
                capabilities: capabilities,
                fetchText: { url in "WEBVTT\n\n00:00:01.000 --> 00:00:09.000\n\(url.absoluteString)\n" })
            await model.start()
            XCTAssertFalse(output.loaded.isEmpty, prefix)
            XCTAssertTrue(output.loaded.allSatisfy { Foreign.atServer($0.0, "192.168.1.9") }, prefix)
            if let cue = model.cue(at: 2) { XCTAssertTrue(Foreign.atServer(URL(string: cue), "192.168.1.9"), prefix) }
        }
    }
}
