import RabbitEarsKit
import SwiftUI

struct UpNextCard: View {
    enum Choice: Hashable { case play, cancel, autoplay }

    @Environment(AppModel.self) private var app
    let upNext: UpNextModel
    let play: () -> Void
    let cancel: () -> Void
    @FocusState private var focus: Choice?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Up next: \(upNext.title)").font(.system(size: 38, weight: .semibold)).lineLimit(2)
            if let line = upNext.line {
                Text(line).font(.system(size: 29)).foregroundStyle(Theme.synopsis).lineLimit(1)
            }
            if let left = upNext.secondsLeft {
                Text("Plays in \(left)s").font(.system(size: 29)).foregroundStyle(Theme.synopsis).monospacedDigit()
            }
            HStack(spacing: 24) {
                Button("Play now", action: play).focused($focus, equals: .play)
                Button("Cancel", action: cancel).focused($focus, equals: .cancel)
                Button {
                    Task { await upNext.setAutoplay(!upNext.autoplay, model: app) }
                } label: {
                    Label("Autoplay", systemImage: upNext.autoplay ? "checkmark.square.fill" : "square")
                }
                .focused($focus, equals: .autoplay)
                .accessibilityValue(upNext.autoplay ? "On" : "Off")
            }
            .buttonStyle(TVButtonStyle())
        }
        .padding(48)
        .frame(maxWidth: 1100, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 28))
        .focusSection()
        .defaultFocus($focus, .play)
        .onAppear { focus = .play }
        .task(id: upNext.autoplay) { if await upNext.countdown() { play() } }
    }
}
