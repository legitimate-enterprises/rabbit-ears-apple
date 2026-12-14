import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A Cast receiver that records what it is sent and says what a test tells it to.
@MainActor
final class FakeCastChannel: CastChannel {
    var sent: [String] = []
    var loads: [CastLoad] = []
    var commands: [String] = []
    var status = CastStatus(state: .idle, positionMs: 0)
    var onMessage: ((String) -> Void)?
    var onStatus: (() -> Void)?
    /// Answers a capabilities request as the receiver does.
    var answers = true

    func send(_ message: String) {
        sent.append(message)
        if answers, message == CastMessage.getCapabilities { onMessage?(Fixtures.castCapabilities) }
    }
    func load(_ request: CastLoad) {
        loads.append(request)
        status = CastStatus(
            state: request.autoplay ? .playing : .paused, positionMs: Int64(request.startSeconds * 1000))
    }
    func play() { commands.append("play") }
    func pause() { commands.append("pause") }
    func seek(toMs ms: Int64) { commands.append("seek \(ms)") }
    func stop() { commands.append("stop") }
}

extension Fixtures {
    static let castCapabilities =
        #"{"type":"capabilities","snapshot":{"decoder":{"protocols":["http","hls"],"containers":["mp4"],"#
        + #""videoCodecs":[],"audioCodecs":["aac"],"subtitleFormats":["webvtt"],"segmentFormats":["fmp4"]},"#
        + #""display":{"width":1920,"height":1080,"refreshRate":60,"hdrFormats":[]},"#
        + #""audioRoute":{"channels":2,"passthroughCodecs":[]},"#
        + #""network":{"discoveredLocally":false,"metered":false,"lowData":false,"vpn":false,"auto":true}}}"#
}

@MainActor
final class CastMessageTests: XCTestCase {
    func testTheReceiversMessagesAreRead() throws {
        guard case .capabilities(let snapshot) = CastMessage(Fixtures.castCapabilities) else {
            return XCTFail("capabilities")
        }
        XCTAssertEqual(snapshot.decoder.subtitleFormats, ["webvtt"])
        XCTAssertEqual(snapshot.display.width, 1920)

        let stream = #"{"type":"stream","stream":\#(Fixtures.stream(session: 8))}"#
        guard case .stream(let moved) = CastMessage(stream) else { return XCTFail("stream") }
        XCTAssertEqual(moved.sessionId, 8)

        XCTAssertEqual(
            CastMessage(#"{"type":"ended","reason":"stopped","positionMs":61000}"#),
            .ended(reason: "stopped", positionMs: 61_000))
        XCTAssertNil(CastMessage(#"{"type":"hello"}"#))
        XCTAssertNil(CastMessage(#"{"type":"stream"}"#), "a stream message without its stream")
        XCTAssertNil(CastMessage("not json"))
    }

    func testALoadCarriesTheStreamAtTheReceiversServerBase() throws {
        var stream: PlaybackStream = Fixtures.decode(
            Fixtures.stream(url: "/api/v2/streams/k2/1/master.m3u8", position: 90_000))
        stream.streamKind = .hls
        let load = try XCTUnwrap(
            CastLoad(
                stream, server: "https://tv.example.com", fileType: "video/x-matroska", station: false, title: "Dune",
                subtitle: "2021"))
        XCTAssertEqual(load.url.absoluteString, "https://tv.example.com/api/v2/streams/k2/1/master.m3u8")
        XCTAssertEqual(load.contentType, "application/x-mpegurl", "HLS whatever the file")
        XCTAssertFalse(load.station)
        XCTAssertEqual(load.startSeconds, 90)
        XCTAssertEqual(load.title, "Dune")
        let custom = try XCTUnwrap(load.customDataObject as? [String: Any])
        XCTAssertEqual(custom["server"] as? String, "https://tv.example.com")
        XCTAssertEqual(custom["sessionId"] as? String, "\(UID.n(7))")
        XCTAssertEqual(
            (custom["stream"] as? [String: Any])?["streamUrl"] as? String, "/api/v2/streams/k2/1/master.m3u8")

        let file = try XCTUnwrap(
            CastLoad(
                Fixtures.decode(Fixtures.stream()), server: "https://tv.example.com", fileType: "audio/flac",
                station: true, title: "", subtitle: nil))
        XCTAssertEqual(file.contentType, "audio/flac", "a file as the server serves it")
        XCTAssertTrue(file.station)
    }

    /// The receiver gets the stream as the server sent it, even a value this client does not know.
    func testALoadCarriesAStreamWithAValueThisClientDoesNotKnow() throws {
        let stream: PlaybackStream = Fixtures.decode(Fixtures.stream(verdict: "remote_render"))
        let load = try XCTUnwrap(
            CastLoad(stream, server: "https://tv.example.com", fileType: nil, station: false, title: "", subtitle: nil))
        let custom = try XCTUnwrap(load.customDataObject as? [String: Any])
        let entry = (custom["stream"] as? [String: Any])?["entry"] as? [String: Any]
        XCTAssertEqual(entry?["verdict"] as? String, "remote_render")
    }

    func testOnlyAddressesOnTheServerItselfGoToTheReceiver() {
        typealias Load = CastLoad?
        func load(url: String = "/api/v2/streams/k1/0/file", sidecar: String = "/s.vtt", key: String = "ab12") -> Load {
            let sidecars =
                #"{"trackId":"\#(UID.n(5))","language":"eng","format":"webvtt","forced":false,"url":"\#(sidecar)"}"#
            let stream: PlaybackStream = Fixtures.decode(
                Fixtures.stream(url: url, sidecars: sidecars, extra: #","streamKey":"\#(key)""#))
            return CastLoad(
                stream, server: "https://tv.example.com", fileType: nil, station: false, title: "", subtitle: nil)
        }
        XCTAssertNotNil(load())
        for bad in ["https://evil.example/f", "//evil.example/f", "http://u:p@tv.example.com/f", "streams/f"] {
            XCTAssertNil(load(url: bad), bad)
            XCTAssertNil(load(sidecar: bad), "sidecar \(bad)")
        }
        for bad in ["../x", "k/1", "k@evil", "k?a=1", ""] {
            XCTAssertNil(load(key: bad), "the receiver builds its artwork address from the key: \(bad)")
        }
    }

    func testAStreamOffTheServerFailsTheCastWithoutALoad() async throws {
        let channel = FakeCastChannel()
        let receiver = try await CastReceiver.connect(channel, server: "https://tv.example.com", name: "Den")
        let output = CastOutput(receiver: receiver, metadata: { ("", nil) }, fileType: { _ in "video/mp4" })
        var failed: String?
        output.onFailure = { failed = $0 }
        let evil = "https://evil.example/f"
        output.load(Fixtures.decode(Fixtures.stream(url: evil)), from: URL(string: evil)!)
        for _ in 0..<250 where failed == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(failed)
        XCTAssertEqual(channel.loads, [])
    }

    func testTheReceiverReachesTheServerAtItsHttpsPublicAddress() {
        let own = URL(string: "http://192.168.1.9:8080/")!
        XCTAssertEqual(
            CastLoad.server(publicURL: URL(string: "https://tv.example.com/"), own: own), "https://tv.example.com")
        XCTAssertEqual(
            CastLoad.server(publicURL: URL(string: "http://tv.example.com"), own: own), "http://192.168.1.9:8080",
            "a plain http public address is no better than this device’s own")
        XCTAssertEqual(CastLoad.server(publicURL: nil, own: own), "http://192.168.1.9:8080")
    }

    func testConnectingAsksForTheReceiversCapabilities() async throws {
        let channel = FakeCastChannel()
        let receiver = try await CastReceiver.connect(channel, server: "https://tv.example.com", name: "Den")
        XCTAssertEqual(channel.sent, [CastMessage.getCapabilities])
        XCTAssertEqual(receiver.snapshot.display.height, 1080)

        let silent = FakeCastChannel()
        silent.answers = false
        do {
            _ = try await CastReceiver.connect(silent, server: "", name: "", timeout: .milliseconds(50))
            XCTFail("a receiver that says nothing is no Rabbit Ears receiver")
        } catch {}
    }

    func testTheReceiversEndIsHeardByTheOutputThatLoadedLast() async throws {
        let channel = FakeCastChannel()
        let receiver = try await CastReceiver.connect(channel, server: "https://tv.example.com", name: "Den")
        let first = CastOutput(receiver: receiver, metadata: { ("", nil) }, fileType: { _ in nil })
        let second = CastOutput(receiver: receiver, metadata: { ("", nil) }, fileType: { _ in nil })
        var heard: [String] = []
        first.onEnd = { heard.append("first ended") }
        second.onEnd = { heard.append("second ended") }
        second.onStopped = { heard.append("second stopped at \($0)") }
        first.load(Fixtures.decode(Fixtures.stream()), from: URL(string: "http://x/f")!)
        second.load(Fixtures.decode(Fixtures.stream()), from: URL(string: "http://x/f")!)
        channel.onMessage?(#"{"type":"ended","reason":"finished","positionMs":5}"#)
        channel.onMessage?(#"{"type":"ended","reason":"error","positionMs":42000}"#)
        XCTAssertEqual(heard, ["second ended", "second stopped at 42000"])
        XCTAssertEqual(second.positionMs, 42_000)
        first.play()
        XCTAssertEqual(channel.commands, [], "only the output in play commands the receiver")
    }
}

@MainActor
final class FakeCastSDK: CastSDK {
    var calls: [String] = []
    var accepts = true
    func start(appID: String) -> Bool {
        calls.append("start \(appID)")
        return accepts
    }
    func showPicker() { calls.append("picker") }
}

@MainActor
final class CastLauncherTests: XCTestCase {
    func testWithoutARegisteredAppIDNothingReachesTheSDKAndNoButtonShows() {
        for id in ["", "REPLACE_ME"] {
            let sdk = FakeCastSDK()
            let launcher = CastLauncher(appID: id, sdk: sdk)
            XCTAssertFalse(launcher.configured)
            launcher.press()
            XCTAssertEqual(sdk.calls, [], id)
        }
    }

    func testTheSDKStartsOnlyOnTheFirstPressAndEachPressOpensThePicker() {
        let sdk = FakeCastSDK()
        let launcher = CastLauncher(appID: "ABCD1234", sdk: sdk)
        XCTAssertTrue(launcher.configured, "the button shows before any device is known")
        XCTAssertEqual(sdk.calls, [], "launching touches nothing")
        launcher.press()
        XCTAssertEqual(sdk.calls, ["start ABCD1234", "picker"])
        XCTAssertTrue(launcher.started)
        launcher.press()
        XCTAssertEqual(sdk.calls, ["start ABCD1234", "picker", "picker"])
    }

    func testAnAppIDTheSDKRefusesOpensNoPicker() {
        let sdk = FakeCastSDK()
        sdk.accepts = false
        let launcher = CastLauncher(appID: "ABCD1234", sdk: sdk)
        launcher.press()
        XCTAssertEqual(sdk.calls, ["start ABCD1234"])
        XCTAssertFalse(launcher.started)
    }
}

extension PlayerModelTests {
    private func castOutput() async throws -> (CastOutput, FakeCastChannel) {
        let channel = FakeCastChannel()
        let receiver = try await CastReceiver.connect(channel, server: "https://tv.example.com", name: "Den")
        let output = CastOutput(receiver: receiver, metadata: { ("Dune", "2021") }, fileType: { _ in "video/mp4" })
        return (output, channel)
    }

    func testCastingEndsTheLocalSessionAndStartsOneForTheReceiverThere() async throws {
        await model.start()
        output.positionMs = 600_000
        transport.routes["POST /playback/sessions"] = (.created, Fixtures.stream(session: 8, position: 600_000))
        let (cast, channel) = try await castOutput()
        await model.move(to: cast)

        XCTAssertEqual(transport.queries(.delete, "/playback/sessions/\(UID.n(7))"), ["positionMs=600000"])
        let body = try XCTUnwrap(transport.json(.post, "/playback/sessions"))
        XCTAssertEqual(body["platform"] as? String, "chromecast")
        XCTAssertEqual(body["positionMs"] as? Int, 600_000)
        let snapshot = try XCTUnwrap(body["snapshot"] as? [String: Any])
        XCTAssertEqual((snapshot["decoder"] as? [String: Any])?["subtitleFormats"] as? [String], ["webvtt"])
        XCTAssertEqual(
            (snapshot["network"] as? [String: Any])?["discoveredLocally"] as? Bool, true,
            "this device’s network group, not the receiver’s placeholder")
        try await until { !channel.loads.isEmpty }
        let load = try XCTUnwrap(channel.loads.first)
        XCTAssertEqual(load.customData.sessionId, "\(UID.n(8))")
        XCTAssertEqual(load.startSeconds, 600)
        XCTAssertEqual(load.title, "Dune")
        XCTAssertFalse(load.station)

        await model.tick()
        XCTAssertFalse(
            transport.paths(.put).contains("/playback/sessions/\(UID.n(8))/throughput"),
            "the receiver reports the position itself")
    }

    func testWhileCastingTheReceiversStreamIsTheSessionAndATrackPickReloadsIt() async throws {
        try serveSubtitles()
        let (cast, channel) = try await castOutput()
        await model.move(to: cast)
        try await until { channel.loads.count == 1 }

        channel.onMessage?(#"{"type":"stream","stream":\#(Fixtures.stream(session: 9))}"#)
        XCTAssertEqual(model.stream?.sessionId, 9, "the receiver’s fallback is the session now")
        XCTAssertEqual(channel.loads.count, 1, "the receiver loaded it itself")

        transport.respond = nil
        transport.routes["PUT /playback/sessions/\(UID.n(9))/position"] = (.noContent, "")
        let full =
            #"{"trackId":"\#(UID.n(5))","language":"eng","format":"webvtt","forced":false,"#
            + #""url":"/api/v2/streams/k1/0/subtitles/5.vtt"}"#
        transport.routes["PUT /playback/sessions/\(UID.n(9))/tracks"] =
            (.ok, Fixtures.update("continue", Fixtures.stream(session: 9, sidecars: full)))
        await model.selectSubtitles(.track(5))
        try await until { channel.loads.count == 2 }
        XCTAssertEqual(channel.loads.last?.customData.stream.sidecars.map(\.trackId), [5])
        XCTAssertNil(model.cue(at: 2), "the receiver draws subtitles")
    }

    func testTheReceiverStoppingResumesHereWhereItStopped() async throws {
        let (cast, channel) = try await castOutput()
        await model.move(to: cast)
        try await until { !channel.loads.isEmpty }
        var stoppedAt: Int64?
        cast.onStopped = { stoppedAt = $0 }
        channel.onMessage?(#"{"type":"ended","reason":"stopped","positionMs":75000}"#)
        let at = try XCTUnwrap(stoppedAt)
        await model.move(to: output, at: at)
        let body = try XCTUnwrap(transport.json(.post, "/playback/sessions"))
        XCTAssertNil(body["platform"], "this device plays it again")
        XCTAssertEqual(body["positionMs"] as? Int, 75_000)
        XCTAssertEqual(output.loaded.last?.0.absoluteString, "https://192.168.1.9/api/v2/streams/k1/0/file")
    }
}

extension PlayerModelTests {
    func testTheReceiverStoppingAndCastingEndingTogetherResumeHereOnce() async throws {
        let (cast, channel) = try await castOutput()
        await model.move(to: cast)
        try await until { !channel.loads.isEmpty }
        let started = transport.paths(.post).filter { $0 == "/playback/sessions" }.count
        let (model, output) = (model!, output!)
        async let stopped: Void = model.move(to: output, at: 75_000)
        async let disconnected: Void = model.move(to: output)
        _ = await (stopped, disconnected)
        XCTAssertEqual(transport.paths(.post).filter { $0 == "/playback/sessions" }.count, started + 1)
        XCTAssertTrue(model.output === output)
    }
}

extension MusicPlayerTests {
    func testCastingMovesTheSongPlayingToTheReceiverAndItsEndPlaysTheNext() async throws {
        await player.play(Fixtures.songs(2), source: "")
        output.positionMs = 30_000
        let channel = FakeCastChannel()
        let receiver = try await CastReceiver.connect(channel, server: "https://tv.example.com", name: "Den")
        let cast = CastOutput(
            receiver: receiver, metadata: { [unowned self] in (player.current?.title ?? "", nil) },
            fileType: { _ in "audio/flac" })
        await player.move(to: cast)

        XCTAssertEqual(transport.queries(.delete, "/playback/sessions/\(UID.n(1))"), ["positionMs=30000"])
        let body = try XCTUnwrap(transport.json(.post, "/playback/sessions"))
        XCTAssertEqual(body["platform"] as? String, "chromecast")
        XCTAssertEqual(body["positionMs"] as? Int, 30_000)
        for _ in 0..<250 where channel.loads.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(channel.loads.first?.contentType, "audio/flac")
        XCTAssertEqual(channel.loads.first?.title, "Song 1")

        channel.onMessage?(#"{"type":"ended","reason":"finished","positionMs":240000}"#)
        for _ in 0..<250 where channel.loads.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(player.current?.id, 2)
        XCTAssertEqual(channel.loads.last?.title, "Song 2")
    }
}

extension MusicPlayerTests {
    private func castOutput() async throws -> (CastOutput, FakeCastChannel) {
        let channel = FakeCastChannel()
        let receiver = try await CastReceiver.connect(channel, server: "https://tv.example.com", name: "Den")
        return (CastOutput(receiver: receiver, metadata: { ("", nil) }, fileType: { _ in "audio/flac" }), channel)
    }

    func testAPausedSongMovesToTheReceiverAndBackPausedWhereItStood() async throws {
        await player.play(Fixtures.songs(2), source: "")
        output.positionMs = 30_000
        await player.pause()
        let (cast, channel) = try await castOutput()
        await player.move(to: cast)
        for _ in 0..<250 where channel.loads.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(transport.json(.post, "/playback/sessions")?["positionMs"] as? Int, 30_000)
        XCTAssertEqual(channel.loads.last?.autoplay, false, "the receiver loads it paused")
        XCTAssertFalse(player.playing)

        await player.move(to: output, at: 45_000)
        XCTAssertEqual(transport.json(.post, "/playback/sessions")?["positionMs"] as? Int, 45_000)
        XCTAssertFalse(output.isPlaying, "back here it waits paused")
        XCTAssertFalse(player.playing)
        XCTAssertEqual(center.shown.last??.playing, false)
    }

    func testThePlayerFollowsTheReceiverPausingSoTheLockScreenPlaysItAgain() async throws {
        await player.play(Fixtures.songs(2), source: "")
        let (cast, channel) = try await castOutput()
        await player.move(to: cast)
        for _ in 0..<250 where channel.loads.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        channel.status.state = .paused
        channel.onStatus?()
        XCTAssertFalse(player.playing)
        XCTAssertEqual(center.shown.last??.playing, false)
        await player.toggle()
        XCTAssertEqual(channel.commands.last, "play")
    }
}

extension OfflineBrowseTests {
    func testCastingADownloadedTitleStartsAServerSession() async throws {
        harness.transport.routes["POST /playback/sessions"] = (.created, Fixtures.stream())
        let snapshot = CapabilitySnapshotBuilder.snapshot(
            FakeCapabilities().current, server: harness.endpoint, maxBitrate: nil)
        var request = Components.Schemas.PlaybackRequest(profileId: 1, itemId: 20, snapshot: snapshot)
        request.platform = .chromecast
        let stream = try await harness.client.startPlayback(body: .json(request)).created.body.json
        XCTAssertFalse(stream.isOnDevice, "a Cast receiver cannot read this device’s file")
        XCTAssertTrue(harness.transport.paths(.post).contains("/playback/sessions"))
    }
}
