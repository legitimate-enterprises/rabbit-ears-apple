import GoogleCast
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Chromecast through the Google Cast SDK: the session the Cast button
/// starts, as a `CastReceiver` the players move onto. The SDK is untouched
/// until the Cast button's first press; with the app ID unset, or no https public address, there is no button.
@MainActor
@Observable
final class Casting: NSObject {
    static let shared = Casting()

    /// The Google Cast app ID the receiver is registered under: the CAST_APP_ID build setting.
    nonisolated static let appID = Bundle.main.object(forInfoDictionaryKey: "CastAppID") as? String ?? ""
    let launcher = CastLauncher(appID: appID, sdk: GoogleCastSDK())
    /// The connected receiver, once it has said what it plays.
    private(set) var receiver: CastReceiver?

    private func connect(_ session: GCKCastSession) async {
        guard let server = AppContext.shared.model.castServer else {
            GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(true)
            return
        }
        do {
            receiver = try await CastReceiver.connect(
                SDKCastChannel(session), server: server, name: session.device.friendlyName ?? "Chromecast")
        } catch {
            // No Rabbit Ears receiver answered: nothing can play there.
            GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(true)
        }
    }
}

extension Casting: @preconcurrency GCKSessionManagerListener {
    func sessionManager(_ manager: GCKSessionManager, didStart session: GCKCastSession) {
        Task { await connect(session) }
    }

    /// The SDK suspends the session while the app is in the background (`suspendSessionsWhenBackgrounded`),
    /// and the receiver plays on meanwhile; back here it is the receiver already in play.
    func sessionManager(_ manager: GCKSessionManager, didResumeCastSession session: GCKCastSession) {
        if let channel = receiver?.channel as? SDKCastChannel, channel.session === session { return channel.reattach() }
        Task { await connect(session) }
    }

    func sessionManager(_ manager: GCKSessionManager, didEnd session: GCKCastSession, withError error: (any Error)?) {
        receiver = nil
    }

    func sessionManager(
        _ manager: GCKSessionManager, didFailToStart session: GCKCastSession, withError error: any Error
    ) {
        receiver = nil
    }
}

/// The SDK started on the Cast button's first press. Its session manager
/// resumes a session still playing on a receiver from an earlier run then.
private final class GoogleCastSDK: CastSDK {
    func start(appID: String) -> Bool {
        let options = GCKCastOptions(discoveryCriteria: GCKDiscoveryCriteria(applicationID: appID))
        options.physicalVolumeButtonsWillControlDeviceVolume = true
        // No diagnostic data to Google.
        options.disableAnalyticsLogging = true
        // Discovery, and the Local Network prompt, start now, at the press, not at a later tap on the SDK's button.
        options.startDiscoveryAfterFirstTapOnCastButton = false
        guard (try? GCKCastContext.setSharedInstanceWith(options)) != nil else { return false }
        GCKCastContext.sharedInstance().sessionManager.add(Casting.shared)
        return true
    }

    func showPicker() { GCKCastContext.sharedInstance().presentCastDialog() }
}

/// One Cast session's media client and the receiver's message namespace.
@MainActor
private final class SDKCastChannel: NSObject, CastChannel {
    let session: GCKCastSession
    private let messages = MessageChannel(namespace: CastMessage.namespace)
    var onMessage: ((String) -> Void)?
    var onStatus: (() -> Void)?

    init(_ session: GCKCastSession) {
        self.session = session
        super.init()
        messages.heard = { [weak self] text in self?.onMessage?(text) }
        session.add(messages)
        reattach()
    }

    /// Hears the media status again, as from the media client a resumed session may have anew.
    func reattach() { session.remoteMediaClient?.add(self) }

    private var media: GCKRemoteMediaClient? { session.remoteMediaClient }

    func send(_ message: String) { messages.sendTextMessage(message, error: nil) }

    func load(_ request: CastLoad) {
        let metadata = GCKMediaMetadata(metadataType: .generic)
        metadata.setString(request.title, forKey: kGCKMetadataKeyTitle)
        if let subtitle = request.subtitle { metadata.setString(subtitle, forKey: kGCKMetadataKeySubtitle) }
        let info = GCKMediaInformationBuilder(contentURL: request.url)
        info.contentID = request.url.absoluteString
        info.contentType = request.contentType
        info.streamType = request.station ? .live : .buffered
        info.metadata = metadata
        let options = GCKMediaLoadOptions()
        options.autoplay = request.autoplay
        options.playPosition = request.startSeconds
        options.customData = request.customDataObject
        media?.loadMedia(info.build(), with: options)
    }

    func play() { media?.play() }
    func pause() { media?.pause() }
    func stop() { media?.stop() }

    func seek(toMs ms: Int64) {
        let options = GCKMediaSeekOptions()
        options.interval = Double(ms) / 1000
        media?.seek(with: options)
    }

    var status: CastStatus {
        guard let media, let status = media.mediaStatus else { return CastStatus(state: .idle, positionMs: 0) }
        let state: CastStatus.State =
            switch status.playerState {
            case .playing: .playing
            case .paused: .paused
            case .buffering: .buffering
            case .loading: .loading
            default: .idle
            }
        let duration = status.mediaInformation?.streamDuration ?? .nan
        return CastStatus(
            state: state, positionMs: Int64(max(0, media.approximateStreamPosition()) * 1000),
            durationMs: duration.isFinite && duration > 0 ? Int64(duration * 1000) : nil)
    }
}

extension SDKCastChannel: @preconcurrency GCKRemoteMediaClientListener {
    func remoteMediaClient(_ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?) {
        onStatus?()
    }
}

/// The SDK calls it on the main thread only.
private final class MessageChannel: GCKCastChannel, @unchecked Sendable {
    var heard: (@MainActor (String) -> Void)?

    override func didReceiveTextMessage(_ message: String) {
        MainActor.assumeIsolated { heard?(message) }
    }
}

/// The Cast button, beside AirPlay's, while casting has an app ID and the server an https public address:
/// until its first press a plain button, which starts the SDK, then the SDK's own.
struct CastButton: View {
    var body: some View {
        let launcher = Casting.shared.launcher
        if AppContext.shared.model.castServer == nil {
            EmptyView()
        } else if launcher.started {
            Picker().frame(width: 44, height: 44).accessibilityLabel("Cast")
        } else if launcher.configured {
            Button(action: launcher.press) {
                Image(systemName: "tv.badge.wifi").font(.title3).foregroundStyle(.white).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Cast")
        }
    }

    private struct Picker: UIViewRepresentable {
        func makeUIView(context: Context) -> GCKUICastButton {
            let button = GCKUICastButton(frame: .zero)
            button.tintColor = .white
            return button
        }

        func updateUIView(_ view: GCKUICastButton, context: Context) {}
    }
}

extension CastOutput {
    /// Back on `local` where the receiver stopped, when it stops on its own.
    func returning(_ model: PlayerModel, to local: any VideoOutput) -> CastOutput {
        onStopped = { [weak model] positionMs in Task { await model?.move(to: local, at: positionMs) } }
        return self
    }
}

extension PlayRequest {
    /// The player's output on `receiver`, which shows the title the player does.
    @MainActor
    func castOutput(_ receiver: CastReceiver, catalog: CatalogModel) -> CastOutput {
        CastOutput(receiver: receiver) { [item, queue] in
            (catalog.catalog.playerTitle(item, edition: queue?.editionName), Catalog.playerSubtitle(item))
        }
    }
}
