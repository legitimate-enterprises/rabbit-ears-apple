import RabbitEarsKit
import SwiftUI

struct ScrubTrack: View {
    let position: Double
    let duration: Double
    let scrubbing: Bool
    let preview: URL?

    private let card = 400.0

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let fraction = duration > 0 ? min(1, max(0, position / duration)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3)).frame(height: 12)
                Capsule().fill(Theme.amber).frame(width: width * fraction, height: 12)
                Capsule().fill(.white).frame(width: 6, height: 44).offset(x: width * fraction - 3)
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottomLeading) {
                if scrubbing, let preview {
                    let center = Scrub.cardCenter(atX: width * fraction, width: width, card: card)
                    PreviewCard(url: preview, seconds: position, width: card)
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
    let width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                LinearGradient(
                    colors: [Color(hex: 0x2E6B8A), Color(hex: 0x17304A)], startPoint: .topLeading,
                    endPoint: .bottomTrailing)
            }
            .frame(width: width, height: width * 9 / 16).clipped()
            Text(Format.clock(seconds: seconds)).font(.system(size: 28, weight: .bold)).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(width: width)
        .background(Theme.card)
        .clipShape(.rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.18)))
        .shadow(color: .black.opacity(0.6), radius: 30, y: 16)
    }
}
