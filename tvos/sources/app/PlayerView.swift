import AVFoundation
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Focus rests on an invisible surface standing for the seek bar.
struct PlayerSurface: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    @Environment(\.scenePhase) private var scenePhase
    let request: PlayRequest
    let close: () -> Void
    let model: PlayerModel
    let output: AVPlayerOutput
    @State private var upNext: UpNextModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showControls = true
    @State private var controlsGone = false
    @State private var lastActivity = Date()
    @State private var scrubbing: Double?
    @State private var remote = RemoteScrub()
    @State private var scan: Task<Void, Never>?
    @State private var popup: Popup?
    @State private var strip = false
    @State private var leaving: String?
    @FocusState private var focus: Focus?

    var body: some View {
        // Read once per render, not on every tick of the timeline below.
        let next = request.queue?.isShuffle == true ? nil : catalog.catalog.nextEpisode(after: request.item)
        ZStack {
            VideoLayer(player: output.player).ignoresSafeArea()
            Button(action: select) { Color.clear }
                .buttonStyle(BareButtonStyle())
                .focused($focus, equals: .surface)
                .disabled(strip || leaving != nil)
                .onMoveCommand(perform: move)
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let now = output.player.currentTime().seconds
                let position = now.isFinite ? now : 0
                ZStack {
                    if let cue = model.cue(at: position) {
                        Text(cue).font(.system(size: 44, weight: .semibold)).multilineTextAlignment(.center)
                            .padding(.horizontal, 20).padding(.vertical, 8)
                            .background(.black.opacity(0.6), in: .rect(cornerRadius: 8))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, showControls || scrubbing != nil ? 300 : 90)
                            .allowsHitTesting(false)
                    }
                    if !controlsGone || scrubbing != nil {
                        controls(position: scrubbing ?? position, playing: position, next: next)
                            .opacity(showControls || scrubbing != nil ? 1 : 0)
                            .disabled(leaving != nil)
                    }
                }
            }
            if let notice = request.together?.leftNotice ?? request.together?.pausedNotice {
                MemberNotice(text: notice).allowsHitTesting(false)
            }
            if let error = model.error {
                VStack(spacing: 30) {
                    Text(error).font(.system(size: 34, weight: .semibold)).multilineTextAlignment(.center)
                    Button("Back", action: backOut).buttonStyle(TVButtonStyle())
                }
                .padding(60).background(Theme.card, in: .rect(cornerRadius: 28))
            }
            if let upNext {
                UpNextCard(upNext: upNext, play: { playNext(upNext.request) }, cancel: leave)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(Theme.safeArea)
            }
            if let leaving { LeaveDialog(text: leaving, keep: keepWatching, exits: exits) }
        }
        .foregroundStyle(Theme.light)
        .background { ArrowPresses(began: pressBegan, ended: pressEnded) }
        .defaultFocus($focus, .surface)
        .onPlayPauseCommand(perform: togglePlay)
        .onExitCommand(perform: back)
        .onAppear {
            output.onEnd = ended
            remote = RemoteScrub(back: app.skipBack.seconds, forward: app.skipForward.seconds)
        }
        .modifier(PlayerLive(request: request, model: model, browser: browser, leave: leave, finish: finish))
        .task(id: lastActivity) {
            guard await ControlsFade.idle(output.player, for: ControlsFade.remoteDelay), popup == nil, scrubbing == nil,
                !strip, leaving == nil
            else { return }
            if !reduceMotion { withAnimation(ControlsFade.animation) { showControls = false } }
            try? await Task.sleep(for: .seconds(ControlsFade.fade))
            if !Task.isCancelled { hideControls() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await model.reportPosition() } }
        }
    }

    private func controls(position: Double, playing: Double, next: Item?) -> some View {
        let duration = output.player.currentItem?.duration.seconds ?? 0
        let total = duration.isFinite ? duration : 0
        let chapters = model.chapters
        return ZStack(alignment: .bottom) {
            LinearGradient(
                stops: strip
                    ? [.init(color: .clear, location: 0.15), .init(color: .black.opacity(0.9), location: 0.65)]
                    : [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.85), location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 0) {
                if let popup {
                    Group {
                        switch popup {
                        case .quality: QualityMenu(model: model, focus: $focus) { close(.pill) }
                        case .subtitles: SubtitlesMenu(model: model, focus: $focus) { close(.subtitles) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.bottom, 24)
                    .focusSection()
                }
                HStack(alignment: .bottom) {
                    heading(chapter: chapters.isEmpty ? nil : chapters.line(at: position))
                    Spacer(minLength: 40)
                    if scrubbing == nil, !strip { buttons(next: next) }
                }
                ScrubTrack(
                    position: position, duration: total, scrubbing: scrubbing != nil,
                    preview: scrubbing.flatMap { model.previewURL(at: $0) }, origin: playing,
                    badges: badges(moved: position - playing), chapterStarts: (0..<chapters.count).map(chapters.start),
                    chapter: chapters.isEmpty ? nil : chapters.line(at: position)
                )
                .padding(.top, 26)
                timeRow(position: position, total: total)
                if strip {
                    ChapterStrip(
                        chapters: chapters, playing: chapters.index(at: playing), picture: model.previewURL,
                        focus: $focus, play: play(from:)
                    )
                    .onMoveCommand { if $0 == .up { closeStrip() } }
                }
            }
            .padding(Theme.safeArea)
        }
    }

    /// For an episode the chapter follows the episode line.
    private func heading(chapter: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 20) {
                Text(catalog.catalog.playerTitle(request.item, edition: request.queue?.editionName))
                    .font(.system(size: 52, weight: .bold)).lineLimit(1)
                if let label = together?.syncLabel { SyncChip(text: label) }
                if output.player.timeControlStatus == .paused || scrubbing != nil { Tag(text: "Paused") }
            }
            let lines = strip ? [] : [Catalog.playerSubtitle(request.item), chapter].compactMap { $0 }
            ForEach(lines, id: \.self) { line in
                Text(line).font(.system(size: 30)).foregroundStyle(Theme.synopsis).lineLimit(1)
            }
        }
    }

    private func buttons(next: Item?) -> some View {
        HStack(spacing: 20) {
            Button {
                open(.quality)
            } label: {
                QualityPill(model: model)
            }
            .focused($focus, equals: .pill)
            .accessibilityLabel("Playback quality: \(model.pill)")
            Button {
                open(.subtitles)
            } label: {
                Label("Subtitles", systemImage: "captions.bubble")
            }
            .focused($focus, equals: .subtitles)
            // A Watch Together plays one title for every member.
            if let next, together == nil {
                Button {
                    playNext(next)
                } label: {
                    Label("Next episode", systemImage: "forward.end.fill")
                }
                .focused($focus, equals: .next)
            } else if together == nil, let next = request.shuffleNext(in: catalog.catalog) {
                Button {
                    playNext(next)
                } label: {
                    Label("Next", systemImage: "forward.end.fill")
                }
                .focused($focus, equals: .next)
            }
        }
        .buttonStyle(PlayerButtonStyle())
        .focusSection()
        .onMoveCommand { if $0 == .down, popup == nil { focus = .surface } }
    }

    private func select() {
        guard let target = scrubbing else { return togglePlay() }
        play(from: target)
    }

    /// One seek, which Watch together sends to the partner too.
    private func play(from target: Double) {
        if let together {
            Task {
                await together.seek(toMs: Int64(target * 1000))
                await together.play()
            }
        } else {
            output.seek(toMs: Int64(target * 1000))
            output.play()
        }
        endScrub()
        closeStrip()
    }

    private func move(_ direction: MoveCommandDirection) {
        switch direction {
        case .left, .right:
            if let seconds = remote.move(direction == .left ? .back : .forward, at: Self.now) { scrub(by: seconds) }
        case .up where showControls && scrubbing == nil: focus = .pill
        case .down where showControls && popup == nil && !model.chapters.isEmpty: openStrip()
        default: poke()
        }
    }

    private func togglePlay() {
        if scrubbing != nil { return select() }
        if output.player.timeControlStatus == .paused { play() } else { pause() }
        poke()
    }

    private func back() {
        if leaving != nil {
            keepWatching()
        } else if upNext != nil {
            leave()
        } else if let open = popup {
            close(open == .quality ? .pill : .subtitles)
        } else if strip {
            closeStrip()
        } else if scrubbing != nil {
            endScrub()
            play()
            poke()
        } else if focus != .surface {
            focus = .surface
            poke()
        } else {
            backOut()
        }
    }

    private func backOut() { if let text = exits.stillWatching { leaving = text } else { leave() } }

    private func keepWatching() {
        leaving = nil
        poke()
        // Focus moves once the surface is enabled again.
        Task { focus = .surface }
    }

    private func open(_ menu: Popup) {
        popup = menu
        poke()
        // Focus moves once the menu's rows exist.
        Task { focus = .option(menu.selected(in: model)) }
    }

    private func close(_ button: Focus) {
        popup = nil
        focus = button
        poke()
    }

    private func poke() {
        (showControls, controlsGone) = (true, false)
        lastActivity = Date()
    }

    /// Focus starts on the chapter at the position shown, which is the pending one while scrubbing.
    private func openStrip() {
        let shown = scrubbing ?? output.player.currentTime().seconds
        strip = true
        poke()
        Task { focus = .chapter(model.chapters.index(at: shown) ?? 0) }
    }

    private func closeStrip() {
        strip = false
        poke()
        // Focus moves once the surface is enabled again.
        Task { focus = .surface }
    }

    private func hideControls() {
        popup = nil
        strip = false
        (showControls, controlsGone) = (false, true)
        focus = .surface
    }

    private var exits: PlayerExit {
        PlayerExit(request: request, model: model, catalog: catalog, browser: browser, close: close)
    }

    private func leave() { exits.leave() }

    /// The cover stays up; the browser swaps the player inside it.
    private func playNext(_ next: Item) {
        exits.finish()
        browser.playNext(next)
    }

    private func playNext(_ next: PlayRequest) { exits.playNext(next) }

    private func ended() {
        guard upNext == nil else { return }
        Task { upNext = await exits.ended(client: app.client, profile: app.activeProfile) }
    }

    private func finish() { exits.finish() }
}

extension PlayerSurface {
    /// The clock `RemoteScrub` times presses on.
    static var now: Double { ProcessInfo.processInfo.systemUptime }

    private var scanning: Bool { remote.scanning(at: Self.now) != nil }

    private func timeRow(position: Double, total: Double) -> some View {
        HStack {
            Text(Format.clock(seconds: position)).monospacedDigit()
            Spacer()
            if scrubbing != nil {
                Text(scanning ? "Release to stop" : "Click to play from here · Back to return")
                    .foregroundStyle(Theme.secondary)
                Spacer()
            }
            Text("-" + Format.clock(seconds: total - position)).monospacedDigit()
        }
        .font(.system(size: 30))
        .padding(.top, 24)
    }

    /// While scanning, its speed; while clicks grow, the total in amber and what the next quick click moves.
    private func badges(moved: Double) -> [ScrubBadge] {
        let total = ScrubBadge(text: RemoteScrub.total(moved))
        if let stage = remote.scanning(at: Self.now) {
            return [ScrubBadge(text: stage.speed, amber: true, stage: stage.number), total]
        }
        guard let next = remote.nextStep(at: Self.now) else { return [total] }
        return [
            ScrubBadge(text: total.text, amber: true), ScrubBadge(text: "next click " + RemoteScrub.amount(next)),
        ]
    }

    /// Pauses on the first move; the answer is false once the target is at 0:00 or the end.
    @discardableResult
    private func scrub(by seconds: Double) -> Bool {
        let duration = output.player.currentItem?.duration.seconds ?? 0
        let now = scrubbing ?? output.player.currentTime().seconds
        guard duration.isFinite, duration > 0, now.isFinite else { return false }
        if scrubbing == nil { pause() }
        let target = min(duration, max(0, now + seconds))
        scrubbing = target
        poke()
        return target > 0 && target < duration
    }

    /// Only a press on the seek bar scans.
    private func pressBegan(_ direction: RemoteScrub.Direction) {
        guard focus == .surface, popup == nil, upNext == nil, model.error == nil else { return }
        remote.pressBegan(direction, at: Self.now)
        scan?.cancel()
        scan = Task {
            try? await Task.sleep(for: .seconds(RemoteScrub.holdDelay))
            while !Task.isCancelled, let move = remote.scan(at: Self.now) {
                if !scrub(by: move) { remote.halt() }
                try? await Task.sleep(for: .seconds(RemoteScrub.scanInterval))
            }
        }
    }

    private func pressEnded() {
        remote.pressEnded(at: Self.now)
        scan?.cancel()
        if scrubbing != nil { poke() }
    }

    private func endScrub() {
        scan?.cancel()
        remote.halt()
        scrubbing = nil
    }
}
