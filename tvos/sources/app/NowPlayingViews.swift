import AVKit
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Up next plays a song when it is selected, and removes one or clears them
/// all, but does not reorder them, which a remote does poorly.
/// Focus runs art, surface, controls from top to bottom; the art takes focus
/// only while the stream carries file details. Left and right only move along the controls.
struct NowPlayingView: View {
    enum Focus: Hashable { case art, surface, previous, shuffle, `repeat` }

    @Environment(MusicPlayer.self) private var player
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Focus?
    @State private var details = false

    var body: some View {
        Group {
            if let tuner = player.station {
                StationNowPlaying(tuner: tuner)
            } else {
                queue
            }
        }
        // Stop, or the queue running out, leaves nothing to show.
        .onChange(of: player.current == nil && player.station == nil) { _, gone in if gone { dismiss() } }
    }

    private var queue: some View {
        ZStack {
            NowPlayingGround()
            Button {
                Task { await player.toggle() }
            } label: {
                Color.clear
            }
            .buttonStyle(BareButtonStyle())
            .focused($focus, equals: .surface)
            .onMoveCommand(perform: move)
            if let song = player.current {
                HStack(alignment: .top, spacing: 96) {
                    nowPlaying(song).frame(width: 760, alignment: .leading)
                    upNext.frame(maxWidth: .infinity, alignment: .topLeading).focusSection()
                }
                .padding(Theme.safeArea)
            } else {
                Text("Nothing is playing").font(.system(size: 40, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
        }
        .foregroundStyle(Theme.light)
        .ignoresSafeArea()
        .defaultFocus($focus, .surface)
        .onChange(of: player.stream?.audio == nil) { _, gone in if gone && focus == .art { focus = .surface } }
        .onPlayPauseCommand { Task { await player.toggle() } }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func nowPlaying(_ song: MusicSong) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            art(song).frame(width: 500, height: 500).shadow(color: .black.opacity(0.5), radius: 40, y: 20)
            TrackLines(title: song.title, artist: song.artistName, album: song.albumTitle).padding(.top, 32)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let time = player.time(song)
                VStack(spacing: 8) {
                    ScrubTrack(position: time.position, duration: time.duration, scrubbing: false, preview: nil)
                    HStack {
                        Text(Format.clock(seconds: time.position))
                        Spacer()
                        Text(time.left)
                    }
                    .font(.system(size: 30)).monospacedDigit()
                }
            }
            .padding(.top, 28)
            controls(song).padding(.top, 24)
        }
    }

    /// Left and right move along these; only Previous and Next change the track.
    private func controls(_ song: MusicSong) -> some View {
        HStack(spacing: 20) {
            Button {
                Task { await player.previous() }
            } label: {
                Label("Previous", systemImage: "backward.end.fill").labelStyle(.iconOnly)
            }
            .buttonStyle(ToggleStyle(on: false))
            .focused($focus, equals: .previous)
            Button {
                Task { await player.next() }
            } label: {
                Label("Next", systemImage: "forward.end.fill").labelStyle(.iconOnly)
            }
            .buttonStyle(ToggleStyle(on: false))
            Button {
                player.setShuffle(!player.queue.shuffled)
            } label: {
                Label("Shuffle", systemImage: "shuffle").labelStyle(.iconOnly)
            }
            .buttonStyle(ToggleStyle(on: player.queue.shuffled))
            .focused($focus, equals: .shuffle)
            Button {
                player.setRepeat(player.queue.repeatMode.cycled)
            } label: {
                Label(
                    player.queue.repeatMode.label,
                    systemImage: player.queue.repeatMode == .one ? "repeat.1" : "repeat"
                )
                .labelStyle(.iconOnly)
            }
            .buttonStyle(ToggleStyle(on: player.queue.repeatMode != .off))
            .focused($focus, equals: .repeat)
            let starred = app.favorites.contains(song.id)
            Button {
                Task { await app.setFavorite(!starred, song.id) }
            } label: {
                Image(systemName: starred ? "star.fill" : "star").accessibilityLabel("Favorite")
            }
            .buttonStyle(ToggleStyle(on: starred))
            .accessibilityAddTraits(starred ? .isSelected : [])
            Button {
                Task { await player.stop() }
            } label: {
                Label("Stop", systemImage: "stop.fill").labelStyle(.iconOnly)
            }
            .buttonStyle(ToggleStyle(on: false))
            AirPlayButton()
        }
        .focusSection()
        .onMoveCommand { if $0 == .up { focus = .surface } }
    }

    private var upNext: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Up next").font(.system(size: 52, weight: .bold))
                Spacer()
                if !player.queue.upNext.isEmpty {
                    Button("Clear") { player.clearUpNext() }.buttonStyle(ToggleStyle(on: false))
                }
            }
            Text("Playing from \(player.queue.source)").font(.system(size: 30)).foregroundStyle(Theme.secondary)
                .padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(Array(player.queue.upNext.prefix(8).enumerated()), id: \.element.id) { index, entry in
                    Button {
                        Task { await player.jump(to: entry.id) }
                    } label: {
                        HStack(spacing: 24) {
                            Text("\(index + 1)").foregroundStyle(Theme.secondary)
                                .frame(width: 56, alignment: .trailing)
                            Text(entry.song.title).font(.system(size: 32, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 20)
                            Text(entry.song.durationMs.map { Format.clock(seconds: Double($0) / 1000) } ?? "")
                                .foregroundStyle(Theme.secondary).monospacedDigit()
                        }
                        .font(.system(size: 30))
                        .padding(.vertical, 18).padding(.horizontal, 16)
                    }
                    .buttonStyle(RowButtonStyle(radius: 12))
                    .contextMenu {
                        Button("Remove from Up next", systemImage: "minus.circle", role: .destructive) {
                            player.removeFromUpNext(entry.id)
                        }
                    }
                }
            }
            .padding(.top, 28)
            if player.queue.upNext.isEmpty {
                Text("Nothing after this").font(.system(size: 30)).foregroundStyle(Theme.secondary).padding(.top, 28)
            }
        }
    }

    /// Select turns the art over to the file details and back.
    @ViewBuilder
    private func art(_ song: MusicSong) -> some View {
        let cover = ArtBlock(id: song.albumId, radius: 20, placeholder: .album)
        if let audio = player.stream?.audio {
            let groups = Format.audioDetails(audio)
            // Under Reduce Motion the faces only crossfade.
            let turn = reduceMotion ? 0.0 : 180
            Button {
                withAnimation(.easeInOut(duration: reduceMotion ? 0.2 : 0.45)) { details.toggle() }
            } label: {
                ZStack {
                    cover.modifier(CardFace(degrees: details ? turn : 0)).opacity(reduceMotion && details ? 0 : 1)
                    FileDetails(groups: groups)
                        .modifier(CardFace(degrees: details ? 0 : -turn)).opacity(reduceMotion && !details ? 0 : 1)
                }
            }
            .buttonStyle(CardButtonStyle(scale: 1.05))
            .focused($focus, equals: .art)
            .onMoveCommand { if $0 == .down { focus = .surface } }
            .accessibilityLabel(details ? "File details" : "Album art")
            .accessibilityValue(
                details ? groups.flatMap(\.rows).map { "\($0.label) \($0.value)" }.joined(separator: ", ") : ""
            )
            .accessibilityHint(details ? "Shows the album art" : "Shows file details")
            .accessibilityAddTraits(details ? .isSelected : [])
        } else {
            cover
        }
    }

    private func move(_ direction: MoveCommandDirection) {
        switch direction {
        case .up: if player.stream?.audio != nil { focus = .art }
        case .down: focus = .previous
        default: break
        }
    }
}

/// Fixed slots, two lines of title then the artist and the album, so what sits
/// below holds still from one song to the next.
struct TrackLines: View {
    let title: String
    let artist: String
    let album: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 60, weight: .bold)).lineLimit(2, reservesSpace: true)
                .minimumScaleFactor(0.6)
            Group {
                Text(artist).font(.system(size: 32, weight: .semibold))
                Text(album).font(.system(size: 30))
            }
            .foregroundStyle(Theme.synopsis).lineLimit(1, reservesSpace: true)
        }
    }
}

/// One face of a card turning about its vertical axis, unseen once past edge-on.
nonisolated private struct CardFace: ViewModifier, Animatable {
    var degrees: Double
    var animatableData: Double {
        get { degrees }
        set { degrees = newValue }
    }

    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0)).opacity(abs(degrees) < 90 ? 1 : 0)
    }
}

/// The file details in the art's 500-point square, in this screen's type scale.
private struct FileDetails: View {
    let groups: [AudioDetailGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.title).font(.system(size: 26, weight: .bold)).frame(height: 34)
                    ForEach(group.rows) { row in
                        HStack(spacing: 10) {
                            Text(row.label).foregroundStyle(Theme.secondary)
                            Spacer(minLength: 10)
                            if let tag = row.tag { Tag(text: tag) }
                            Text(row.value).monospacedDigit()
                                .fontWeight(row.tone == .plain ? .medium : .semibold)
                                .foregroundStyle(Self.color(row.tone))
                        }
                        .font(.system(size: 26)).lineLimit(1).frame(height: 38)
                    }
                }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.card, in: .rect(cornerRadius: 20))
    }

    private static func color(_ tone: AudioDetailRow.Tone) -> Color {
        switch tone {
        case .plain: Theme.light
        case .success: Theme.green
        case .caution: Theme.amber
        }
    }
}

struct NowPlayingGround: View {
    var body: some View {
        LinearGradient(colors: [Color(hex: 0x2D2326), Theme.ground], startPoint: .topLeading, endPoint: .bottom)
    }
}

/// Sends the music to AirPlay speakers; Apple TV cannot send video out. The picker's custom style leaves its focus
/// look to the app, which lights it white as the buttons beside it are.
struct AirPlayButton: View {
    @State private var focused = false

    var body: some View {
        RoutePicker(focused: $focused)
            .frame(width: 96, height: 64)
            .background(focused ? Theme.light : Theme.control, in: .capsule)
            .scaleEffect(focused ? 1.05 : 1)
            .shadow(color: .black.opacity(focused ? 0.7 : 0), radius: 30, y: 26)
            .animation(.easeOut(duration: 0.15), value: focused)
            .accessibilityLabel("AirPlay")
    }

    private struct RoutePicker: UIViewRepresentable {
        @Binding var focused: Bool

        func makeUIView(context: Context) -> Picker {
            let view = Picker()
            view.routePickerButtonStyle = .custom
            view.focusChanged = { focused = $0 }
            return view
        }

        func updateUIView(_ view: Picker, context: Context) {
            view.tintColor = UIColor(focused ? Theme.ground : Theme.light)
        }
    }

    /// Reports focus moving onto or off the button inside it.
    final class Picker: AVRoutePickerView {
        var focusChanged: (Bool) -> Void = { _ in }

        override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
            super.didUpdateFocus(in: context, with: coordinator)
            focusChanged(context.nextFocusedView?.isDescendant(of: self) == true)
        }
    }
}

private struct ToggleStyle: ButtonStyle {
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 28, weight: .bold))
            .labelStyle(TVLabelStyle())
            .padding(.horizontal, 24)
            .frame(height: 64)
            .background(Theme.control, in: .capsule)
            .modifier(OnText(on: on))
            .modifier(FocusLift(scale: 1.05))
    }

    private struct OnText: ViewModifier {
        @Environment(\.isFocused) private var focused
        let on: Bool
        func body(content: Content) -> some View {
            if on && !focused { content.foregroundStyle(Theme.amber) } else { content }
        }
    }
}
