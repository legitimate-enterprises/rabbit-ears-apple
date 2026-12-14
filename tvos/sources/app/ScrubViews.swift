import RabbitEarsKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

struct ScrubTrack: View {
    let position: Double
    let duration: Double
    let scrubbing: Bool
    let preview: URL?
    /// Where Back returns to.
    var origin: Double?
    var badges: [ScrubBadge] = []
    var chapterStarts: [Double] = []
    /// The chapter at the position, for the preview card.
    var chapter: String?

    private let card = 400.0

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let fraction = duration > 0 ? min(1, max(0, position / duration)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3)).frame(height: 12)
                Capsule().fill(Theme.amber).frame(width: width * fraction, height: 12)
                ForEach(chapterStarts.filter { $0 > 0 && $0 < duration }, id: \.self) { start in
                    Rectangle().fill(Color(hex: Palette.chapterMark)).frame(width: 6, height: 14)
                        .offset(x: width * start / duration - 3)
                }
                if scrubbing, let origin, duration > 0 {
                    Rectangle().fill(.white.opacity(0.7)).frame(width: 4, height: 28)
                        .offset(x: width * min(1, max(0, origin / duration)) - 2)
                }
                Capsule().fill(.white).frame(width: 6, height: 44).offset(x: width * fraction - 3)
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottomLeading) {
                if scrubbing {
                    let center = Scrub.cardCenter(atX: width * fraction, width: width, card: card)
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 16) { ForEach(badges, id: \.self, content: ScrubBadgeView.init) }
                        if let preview { PreviewCard(url: preview, seconds: position, chapter: chapter, width: card) }
                    }
                    .offset(x: center - card / 2, y: -40)
                }
            }
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Seek")
        .accessibilityValue(Format.clock(seconds: position))
    }
}

struct PreviewCard: View {
    let url: URL
    let seconds: Double
    var chapter: String?
    let width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                LinearGradient(
                    colors: Palette.preview.prefix(2).map { Color(hex: $0) }, startPoint: .topLeading,
                    endPoint: .bottomTrailing)
            }
            .frame(width: width, height: width * 9 / 16).clipped()
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text(Format.clock(seconds: seconds)).font(.system(size: 28, weight: .bold)).monospacedDigit()
                Spacer(minLength: 0)
                if let chapter {
                    Text(chapter).font(.system(size: 24)).foregroundStyle(Theme.synopsis).lineLimit(1)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(width: width)
        .background(Theme.card)
        .clipShape(.rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.18)))
        .shadow(color: .black.opacity(0.6), radius: 30, y: 16)
    }
}

/// The amber one leads: a scan's speed, or a total while clicks are growing.
struct ScrubBadge: Hashable {
    let text: String
    var amber = false
    /// The scan's stage, drawn as that many of four dots.
    var stage: Int?
}

struct ScrubBadgeView: View {
    let badge: ScrubBadge

    init(_ badge: ScrubBadge) { self.badge = badge }

    var body: some View {
        HStack(spacing: 16) {
            Text(badge.text).monospacedDigit()
            if let stage = badge.stage {
                HStack(spacing: 8) {
                    ForEach(1...4, id: \.self) { dot in
                        Circle().fill(Theme.ground.opacity(dot <= stage ? 1 : 0.3)).frame(width: 16, height: 16)
                    }
                }
            }
        }
        .font(.system(size: 26, weight: .bold))
        .foregroundStyle(badge.amber ? Theme.ground : Theme.light)
        .padding(.horizontal, 20)
        .frame(height: 56)
        .background(badge.amber ? Theme.amber : .white.opacity(0.16), in: .capsule)
        .fixedSize()
    }
}

/// One card a chapter, its picture the seek-preview frame just after its start.
struct ChapterStrip: View {
    let chapters: Chapters
    /// The chapter at the playback position.
    let playing: Int?
    let picture: (Double) -> URL?
    var focus: FocusState<PlayerSurface.Focus?>.Binding
    let play: (Double) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 40) {
                ForEach(0..<chapters.count, id: \.self) { index in
                    Button {
                        play(chapters.start(index))
                    } label: {
                        card(index)
                    }
                    .buttonStyle(CardButtonStyle())
                    .focused(focus, equals: .chapter(index))
                }
            }
            .padding(.vertical, 30)
        }
        .scrollClipDisabled()
        .focusSection()
        .padding(.top, 24)
    }

    private func card(_ index: Int) -> some View {
        let start = chapters.start(index)
        let now = index == playing
        return VStack(alignment: .leading, spacing: 10) {
            // Frames are 10 s apart, so 5 s in rounds to the first frame after the start.
            AsyncImage(url: picture(start + 5)) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                LinearGradient(
                    colors: Palette.preview.prefix(2).map { Color(hex: $0) }, startPoint: .topLeading,
                    endPoint: .bottomTrailing)
            }
            .frame(width: 320, height: 180).clipShape(.rect(cornerRadius: 12))
            Text(chapters.label(index)).font(.system(size: 26, weight: .bold)).lineLimit(1)
            Text(Format.clock(seconds: start) + (now ? " · Playing" : "")).font(.system(size: 24)).monospacedDigit()
                .foregroundStyle(now ? Theme.amber : Theme.synopsis)
        }
        .frame(width: 320, alignment: .leading)
    }
}

/// Hears Left and Right on the remote go down and come up, which move
/// commands do not tell. Its recognizer sits on the window, so it hears
/// every arrow press while the player is on screen, whatever has focus.
struct ArrowPresses: UIViewRepresentable {
    let began: (RemoteScrub.Direction) -> Void
    let ended: () -> Void

    func makeUIView(context: Context) -> Host {
        Host(recognizer: ArrowPressRecognizer(began: began, ended: ended))
    }

    func updateUIView(_ view: Host, context: Context) {
        (view.recognizer.began, view.recognizer.ended) = (began, ended)
    }

    final class Host: UIView {
        let recognizer: ArrowPressRecognizer

        init(recognizer: ArrowPressRecognizer) {
            self.recognizer = recognizer
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            recognizer.view?.removeGestureRecognizer(recognizer)
            newWindow?.addGestureRecognizer(recognizer)
        }
    }
}

/// Never recognizes, so presses reach focus and move commands as before.
final class ArrowPressRecognizer: UIGestureRecognizer {
    var began: (RemoteScrub.Direction) -> Void
    var ended: () -> Void

    init(began: @escaping (RemoteScrub.Direction) -> Void, ended: @escaping () -> Void) {
        (self.began, self.ended) = (began, ended)
        super.init(target: nil, action: nil)
        allowedPressTypes = [UIPress.PressType.leftArrow, .rightArrow].map { NSNumber(value: $0.rawValue) }
        allowedTouchTypes = []
        cancelsTouchesInView = false
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesBegan(presses, with: event)
        for press in presses {
            if press.type == .leftArrow { began(.back) } else if press.type == .rightArrow { began(.forward) }
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesEnded(presses, with: event)
        release()
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesCancelled(presses, with: event)
        release()
    }

    /// Failing resets the recognizer for the next press.
    private func release() {
        ended()
        state = .failed
    }
}
