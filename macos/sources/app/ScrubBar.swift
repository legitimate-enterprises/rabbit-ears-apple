import RabbitEarsKit
import SwiftUI

/// The player's seek bar. While the pointer is over it or dragging, a card
/// shows the stream's preview frame for that position and the chapter
/// there; with neither, no card.
struct ScrubBar: View {
    let position: Double
    let duration: Double
    let previewURL: (Double) -> URL?
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void
    var chapters = Chapters([])
    @State private var pointerX: Double?
    @State private var dragging = false

    private let card = 260.0

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let fraction = duration > 0 ? min(1, max(0, position / duration)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                Capsule().fill(Theme.amber).frame(width: width * fraction, height: 4)
                if let pointer = pointerX, duration > 0,
                    let index = chapters.index(at: Scrub.seconds(atX: pointer, width: width, duration: duration))
                {
                    let start = chapters.start(index)
                    let end = index + 1 < chapters.count ? chapters.start(index + 1) : duration
                    Capsule().fill(.white.opacity(0.55)).frame(width: width * (end - start) / duration, height: 6)
                        .offset(x: width * start / duration)
                }
                ForEach((0..<chapters.count).map(chapters.start).filter { $0 > 0 && $0 < duration }, id: \.self) {
                    Rectangle().fill(Color(hex: 0x0B0F14)).frame(width: 3, height: 6).offset(
                        x: width * $0 / duration - 1.5)
                }
                Circle().fill(Theme.amber).frame(width: 14, height: 14).offset(x: width * fraction - 7)
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottomLeading) {
                if let pointer = pointerX, duration > 0 {
                    let seconds = Scrub.seconds(atX: pointer, width: width, duration: duration)
                    let url = previewURL(seconds)
                    let chapter = chapters.isEmpty ? nil : chapters.line(at: seconds)
                    if url != nil || chapter != nil {
                        // Clear of the chapter line above the bar when there is one.
                        previewCard(url: url, seconds: seconds, chapter: chapter)
                            .offset(
                                x: Scrub.cardCenter(atX: pointer, width: width, card: card) - card / 2,
                                y: chapter == nil ? -30 : -70
                            )
                            .allowsHitTesting(false)
                    }
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard duration > 0 else { return }
                        dragging = true
                        pointerX = drag.location.x
                        onScrub(Scrub.seconds(atX: drag.location.x, width: width, duration: duration))
                    }
                    .onEnded { drag in
                        dragging = false
                        pointerX = nil
                        guard duration > 0 else { return }
                        onCommit(Scrub.seconds(atX: drag.location.x, width: width, duration: duration))
                    }
            )
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): if !dragging { pointerX = point.x }
                case .ended: if !dragging { pointerX = nil }
                }
            }
        }
        .frame(height: 24)
        .accessibilityElement()
        .accessibilityLabel("Seek")
        .accessibilityValue(Format.clock(seconds: position))
        .accessibilityAdjustableAction { direction in
            onCommit(max(0, position + (direction == .increment ? 10 : -10)))
        }
    }

    private func previewCard(url: URL?, seconds: Double, chapter: String?) -> some View {
        VStack(spacing: 0) {
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    LinearGradient(
                        colors: [Color(hex: 0x2E6B8A), Color(hex: 0x17304A), Color(hex: 0x0E1C2C)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                .frame(width: card, height: card * 9 / 16).clipped()
            }
            HStack(spacing: 10) {
                Text(Format.clock(seconds: seconds))
                Spacer(minLength: 0)
                if let chapter { Text(chapter).fontWeight(.regular).foregroundStyle(Theme.synopsis).lineLimit(1) }
            }
            .font(.system(size: 12, weight: .semibold)).monospacedDigit().padding(.horizontal, 10).padding(.vertical, 6)
        }
        .frame(width: card)
        .background(Theme.ground)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.18)))
        .shadow(color: .black.opacity(0.6), radius: 15, y: 10)
    }
}
