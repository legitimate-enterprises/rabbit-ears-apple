import XCTest

@testable import RabbitEarsKit

final class ServerEndpointTests: XCTestCase {
    func testATypedOrPastedAddressIsTheHTTPSAddressOfItsHost() {
        let cases = [
            "media.example.com": "https://media.example.com",
            "https://media.example.com/": "https://media.example.com",
            "http://media.example.com": "https://media.example.com",
            "Media.Example.com:443 ": "https://media.example.com",
            "media.example.com:8443": "https://media.example.com:8443",
            "https://media.example.com/join/7KQ4-MNP2": "https://media.example.com",
            "media.example.com/some/page?x=1#top": "https://media.example.com",
            "192.168.1.20:8477": "https://192.168.1.20:8477",
            "http://user:secret@10.0.0.5:80/": "https://10.0.0.5:80",
            "[fd00::1]:9000": "https://[fd00::1]:9000",
        ]
        for (input, want) in cases {
            XCTAssertEqual(ServerEndpoint(userInput: input)?.baseURL.absoluteString, want, input)
        }
        for input in ["", "  ", "my server", "ftp://media.example.com", "https://"] {
            XCTAssertNil(ServerEndpoint(userInput: input), input)
        }
    }

    func testPlainHTTPIsTriedOnTheTypedPortOrTheServersOwn() {
        let cases = [
            "nas.local": "http://nas.local:8477",
            "nas.local:443": "http://nas.local:8477",
            "nas.local:80": "http://nas.local:80",
            "192.168.1.20:9000": "http://192.168.1.20:9000",
        ]
        for (input, want) in cases {
            XCTAssertEqual(ServerEndpoint(userInput: input)?.plain.baseURL.absoluteString, want, input)
        }
    }

    func testAnAddressShowsItsHostAndOnlyAPortThatIsNotTheDefault() {
        let cases = [
            "https://media.example.com": "media.example.com",
            "https://media.example.com:443": "media.example.com",
            "https://media.example.com:8443": "media.example.com:8443",
            "https://media.example.com:8477": "media.example.com:8477",
            "http://192.168.1.20:8477": "192.168.1.20",
            "http://192.168.1.20:9000": "192.168.1.20:9000",
            "http://nas.local": "nas.local:80",
            "http://[fd00::1]:8477": "[fd00::1]",
        ]
        for (url, want) in cases {
            let endpoint = ServerEndpoint(baseURL: URL(string: url)!)
            XCTAssertEqual(endpoint.display, want, url)
            XCTAssertEqual(endpoint.encrypted, url.hasPrefix("https"), url)
        }
        for typed in ["media.example.com", "media.example.com:8443", "[fd00::1]"] {
            XCTAssertEqual(ServerEndpoint(userInput: typed)?.display, typed)
        }
    }

    func testLocalNetworkMeansAPrivateOrLinkLocalHost() {
        let local = [
            "localhost", "mini.local", "10.1.2.3", "172.16.0.1", "172.31.9.9", "192.168.1.20", "169.254.1.1",
            "[fd00::1]", "[fe80::1]", "127.0.0.1",
        ]
        let remote = [
            "media.example.com", "8.8.8.8", "172.32.0.1", "[2001:db8::1]", "100.64.0.1", "10.0.0.1.example.com",
        ]
        for host in local { XCTAssertTrue(ServerEndpoint(userInput: host)!.isLocalNetwork, host) }
        for host in remote { XCTAssertFalse(ServerEndpoint(userInput: host)!.isLocalNetwork, host) }
    }

    func testResolvesServerRelativeStreamPaths() {
        let endpoint = ServerEndpoint(userInput: "https://media.example.com:9000")!
        XCTAssertEqual(
            endpoint.resolve("/api/v2/streams/k/0/master.m3u8").absoluteString,
            "https://media.example.com:9000/api/v2/streams/k/0/master.m3u8")
    }
}
