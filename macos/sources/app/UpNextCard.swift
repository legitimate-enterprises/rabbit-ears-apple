import RabbitEarsKit
import SwiftUI

/// The card at a title's end; it counts down to the next item while Autoplay is on.
struct UpNextCard: View {
    @Environment(AppModel.self) private var app
    let upNext: UpNextModel
    let play: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Up next: \(upNext.title)").font(.system(size: 15, weight: .semibold)).lineLimit(2)
            if let line = upNext.line {
                Text(line).font(.system(size: 13)).foregroundStyle(Theme.synopsis).lineLimit(1)
            }
            if let left = upNext.secondsLeft {
                Text("Plays in \(left)s").font(.system(size: 13)).foregroundStyle(Theme.synopsis).monospacedDigit()
            }
            HStack(spacing: 10) {
                Button("Play now", action: play).buttonStyle(PrimaryButtonStyle())
                Button("Cancel", action: cancel).buttonStyle(SecondaryButtonStyle())
                Toggle(
                    "Autoplay",
                    isOn: Binding(
                        get: { upNext.autoplay },
                        set: { on in Task { await upNext.setAutoplay(on, model: app) } })
                )
                .toggleStyle(.checkbox)
            }
        }
        .padding(16)
        .frame(maxWidth: 420, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 12))
        .task(id: upNext.autoplay) { if await upNext.countdown() { play() } }
    }
}
