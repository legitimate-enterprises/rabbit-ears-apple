import AVKit
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The full-screen player. The model and its AVPlayer are built once per
/// request, not on every re-render of the browsing views behind it.
struct PlayerScreen: View {
    let request: PlayRequest
    let client: Client
    let endpoint: ServerEndpoint
    let profileId: UID
    let pip: PictureInPicture
    let close: () -> Void
    @Environment(CatalogModel.self) private var catalog
    @State private var model: PlayerModel?
    @State private var output: AVPlayerOutput?
    @State private var capabilities: SystemCapabilities?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model, let output, let capabilities {
                PlayerSurface(
                    request: request, close: close, model: model, output: output, capabilities: capabilities, pip: pip)
            }
        }
        .task {
            AudioSession.activateVideo()
            let output = AVPlayerOutput(player: pip.player)
            let capabilities = AppContext.shared.capabilities
            let cast = Casting.shared.receiver.map { request.castOutput($0, catalog: catalog) }
            let model = PlayerModel(
                client: client, replica: catalog.replica, endpoint: endpoint, profileId: profileId,
                item: request.item, output: cast ?? output, capabilities: capabilities,
                device: UIDevice.current.model, playlistId: request.queue?.playlistId,
                index: request.queue?.playIndex, collectionId: request.queue?.collectionId)
            _ = cast?.returning(model, to: output)
            self.output = output
            self.capabilities = capabilities
            self.model = model
            await model.start(request)
        }
        .onDisappear { request.together?.detach() }
    }
}

struct PlayerSurface: View {
    enum Popup { case quality, subtitles, chapters }

    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    @Environment(\.scenePhase) private var scenePhase
    let request: PlayRequest
    let close: () -> Void
    let model: PlayerModel
    let output: AVPlayerOutput
    let capabilities: SystemCapabilities
    let pip: PictureInPicture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showControls = true
    @State private var controlsGone = false
    @State private var lastActivity = Date()
    @State private var scrubbing: Double?
    @State private var popup: Popup?
    @State private var upNext: UpNextModel?
    /// What the Leaving the player dialog says, while it is up.
    @State private var asking: String?

    var body: some View {
        // Read once per render, not on every tick of the timeline below.
        let next = request.queue?.isShuffle == true ? nil : catalog.catalog.nextEpisode(after: request.item)
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(pip: pip, close: back).ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture { showControls ? hide() : poke() }
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let now = Double(model.output.positionMs) / 1000
                ZStack {
                    if let cast = model.output as? CastOutput {
                        AirPlayNotice(name: cast.receiver.name, icon: "tv")
                    } else if output.isExternal {
                        AirPlayNotice(name: capabilities.airPlayName)
                    }
                    if let cue = model.cue(at: now) {
                        CaptionText(cue, size: 18)
                            .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, showControls ? 110 : 30)
                            .allowsHitTesting(false)
                    }
                    if !controlsGone { controls(now: now, next: next).opacity(showControls ? 1 : 0) }
                }
            }
            if let devices = request.together?.waiting {
                WaitingCard(devices: devices).transition(.opacity)
            } else if let notice = request.together?.leftNotice ?? request.together?.pausedNotice {
                Label(notice, systemImage: request.together?.leftNotice == nil ? "pause.fill" : "person.fill.xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Theme.ground.opacity(0.92), in: .rect(cornerRadius: 10))
                    .frame(maxHeight: .infinity, alignment: .center).offset(y: -76)
                    .allowsHitTesting(false)
            }
            if let error = model.error {
                VStack(spacing: 12) {
                    Text(error).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
                    Button("Back", action: back).buttonStyle(SecondaryButtonStyle())
                }
                .padding(24).background(Theme.card, in: .rect(cornerRadius: 14)).padding(24)
            }
            if let upNext {
                UpNextCard(upNext: upNext, play: { playNext(upNext.request) }, cancel: leave)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(16)
            }
        }
        .foregroundStyle(Theme.primary)
        .statusBarHidden(!browser.pictureInPicture)
        .persistentSystemOverlays(browser.pictureInPicture ? .automatic : .hidden)
        .task(id: lastActivity) {
            guard await ControlsFade.idle(output.player, for: ControlsFade.delay), popup == nil, scrubbing == nil
            else { return }
            if !reduceMotion { withAnimation(ControlsFade.animation) { showControls = false } }
            try? await Task.sleep(for: .seconds(ControlsFade.fade))
            if !Task.isCancelled { (showControls, controlsGone) = (false, true) }
        }
        .onChange(of: request.together?.pausedNotice) { poke() }
        .task(id: ObjectIdentifier(model.output)) {
            await AppContext.shared.center.showVideo(
                nowPlaying, output: model.output, toggle: togglePlay, seek: { seek(toMs: $0) }, skip: skip)
        }
        .onChange(of: Casting.shared.receiver.map(ObjectIdentifier.init)) { Task { await followCast() } }
        .alert("Leaving the player", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button("Keep Watching") {}.keyboardShortcut(.defaultAction)
            Button("Leave Watch Together") { exits.leave() }
            Button("End for All", role: .destructive) { exits.endForAll() }
        } message: {
            Text(asking ?? "")
        }
        // A menu holds the fade, so closing one, however it closes, is activity.
        .onChange(of: popup) { poke() }
        .onAppear {
            output.onEnd = ended
            (model.output as? CastOutput)?.onEnd = ended
        }
        .modifier(PlayerLive(request: request, model: model, browser: browser, leave: leave, finish: finish))
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { Task { await model.reportPosition() } }
        }
    }

    private func controls(now: Double, next: Item?) -> some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.6), location: 0), .init(color: .clear, location: 0.22),
                    .init(color: .clear, location: 0.65), .init(color: .black.opacity(0.75), location: 1),
                ], startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            VStack {
                header
                Spacer()
                center
                Spacer()
                footer(now: now, next: next)
            }
            // Inside the safe area, so the notch and home indicator stay clear in either orientation.
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            PlayerButton(icon: "chevron.left", label: "Back", action: back)
            VStack(alignment: .leading, spacing: 2) {
                Text(catalog.catalog.playerTitle(request.item, edition: request.queue?.editionName))
                    .font(.system(size: 18, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                if let sub = Catalog.playerSubtitle(request.item) {
                    Text(sub).font(.system(size: 13)).foregroundStyle(Theme.synopsis)
                }
            }
            Spacer(minLength: 0)
            if let together = request.together, let label = together.syncLabel {
                SyncChip(label: label) { Task { await together.leave() } }.scaleEffect(0.85)
            }
            if pip.controller != nil {
                PlayerButton(icon: "pip.enter", label: "Picture in picture") { pip.start() }
            }
            RoutePicker().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
            CastButton()
        }
    }

    private var center: some View {
        HStack(spacing: 40) {
            SkipButton(app.skipBack, forward: false, size: 34) { skip(-app.skipBack.seconds) }
            Button(action: togglePlay) {
                Image(systemName: model.output.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 32)).frame(width: 72, height: 72)
                    .background(.white.opacity(0.14), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.output.isPaused ? "Play" : "Pause")
            SkipButton(app.skipForward, forward: true, size: 34) { skip(app.skipForward.seconds) }
        }
    }

    private func footer(now: Double, next: Item?) -> some View {
        let total = Double(model.output.durationMs ?? 0) / 1000
        let chapters = model.chapters
        return VStack(spacing: 10) {
            if !chapters.isEmpty { chapterLine(chapters, now: now) }
            HStack(spacing: 12) {
                Text(Format.clock(seconds: scrubbing ?? now)).monospacedDigit()
                ScrubBar(
                    position: scrubbing ?? now, duration: total, previewURL: model.previewURL(at:),
                    onScrub: {
                        scrubbing = $0
                        poke()
                    },
                    onCommit: { target in
                        seek(toMs: Int64(target * 1000))
                        scrubbing = nil
                        poke()
                    }, chapters: chapters)
                Text("-" + Format.clock(seconds: total - (scrubbing ?? now))).monospacedDigit()
            }
            .font(.system(size: 13))
            .foregroundStyle(Color(hex: 0xE5E5EA))
            ZStack {
                HStack(spacing: 4) {
                    Spacer()
                    PlayerButton(icon: "captions.bubble", label: "Subtitles") { toggle(.subtitles) }
                        .overlay(alignment: .bottomTrailing) {
                            if popup == .subtitles {
                                let tracks = request.item.kind == .movie || request.item.kind == .episode
                                SubtitlesPopup(model: model, offersTracks: tracks) { popup = nil }
                                    .offset(y: -52).fixedSize()
                            }
                        }
                    if request.together?.inSync == true {
                        EmptyView()
                    } else if let next {
                        PlayerButton(icon: "forward.end.fill", label: "Next episode") { playNext(next) }
                    } else if let next = request.shuffleNext(in: catalog.catalog) {
                        PlayerButton(icon: "forward.end.fill", label: "Next") { playNext(next) }
                    }
                }
                QualityPill(model: model, open: popup == .quality) { toggle(.quality) }
                    .overlay(alignment: .bottom) {
                        if popup == .quality {
                            QualityPopup(model: model, capabilities: capabilities) { popup = nil }
                                .offset(y: -52).fixedSize()
                        }
                    }
            }
            .frame(minHeight: 44)
        }
    }

    private func chapterLine(_ chapters: Chapters, now: Double) -> some View {
        ChapterLine(
            chapters: chapters, seconds: scrubbing ?? now, open: popup == .chapters, toggle: { toggle(.chapters) },
            move: moveChapter
        )
        .overlay(alignment: .bottomLeading) {
            if popup == .chapters {
                ChapterPopup(chapters: chapters, playing: chapters.index(at: now)) { start in
                    popup = nil
                    seek(toMs: Int64((start * 1000).rounded()))
                }
                .offset(y: -52).fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ menu: Popup) {
        popup = popup == menu ? nil : menu
        poke()
    }

    private func poke() {
        (showControls, controlsGone) = (true, false)
        lastActivity = Date()
    }

    private func hide() {
        if popup != nil {
            popup = nil
        } else {
            (showControls, controlsGone) = (false, true)
        }
    }

    private func nowPlaying() -> NowPlayingInfo {
        VideoTransport(back: app.skipBack, forward: app.skipForward).nowPlaying(
            title: catalog.catalog.playerTitle(request.item, edition: request.queue?.editionName),
            subtitle: Catalog.playerSubtitle(request.item), itemId: request.item.id,
            durationMs: model.output.durationMs, output: model.output)
    }

    /// Onto the Cast receiver just connected, or back here from one gone.
    private func followCast() async {
        guard let receiver = Casting.shared.receiver else { return await model.move(to: output) }
        let cast = request.castOutput(receiver, catalog: catalog).returning(model, to: output)
        cast.onEnd = ended
        await model.move(to: cast)
    }

    /// While in sync, play, pause and seek go through Watch together so both players follow.
    private var shared: WatchTogetherModel? { request.together?.inSync == true ? request.together : nil }

    private func togglePlay() {
        let paused = model.output.isPaused
        if let shared {
            Task { paused && !shared.held ? await shared.play() : await shared.pause() }
        } else if paused {
            model.output.play()
        } else {
            model.output.pause()
        }
        if !paused { Task { await model.reportPosition() } }
        poke()
    }

    private func skip(_ seconds: Double) {
        seek(toMs: model.output.positionMs + Int64(seconds * 1000))
        poke()
    }

    /// From the position a pending seek is headed to, so quick presses go a chapter each.
    private func moveChapter(forward: Bool) {
        let chapters = model.chapters
        let from = Double(model.output.positionMs) / 1000
        if let target = forward ? chapters.next(after: from) : chapters.previous(before: from) {
            seek(toMs: Int64((target * 1000).rounded()))
        }
        poke()
    }

    private func seek(toMs ms: Int64) {
        if let shared {
            Task { await shared.seek(toMs: max(0, ms)) }
        } else {
            model.output.seek(toMs: max(0, ms))
        }
    }

    private var exits: PlayerExit {
        PlayerExit(request: request, model: model, catalog: catalog, browser: browser, close: close)
    }

    private func leave() { exits.leave() }

    /// A viewer's own Back or close asks first while others watch on.
    private func back() {
        if let text = exits.stillWatching { asking = text } else { exits.leave() }
    }

    /// The cover stays up; the browser swaps the player inside it.
    private func playNext(_ next: Item) {
        exits.finish()
        NotificationCenter.default.post(name: .playNext, object: next.id)
    }

    private func playNext(_ next: PlayRequest) { exits.playNext(next) }

    private func ended() {
        guard upNext == nil else { return }
        Task { upNext = await exits.ended(client: app.client, profile: app.activeProfile) }
    }

    private func finish() { exits.finish() }
}

extension Notification.Name {
    static let playNext = Notification.Name("enterprises.legitimate.rabbit-ears.play-next")
}

struct PlayerButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 22
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size)).frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
