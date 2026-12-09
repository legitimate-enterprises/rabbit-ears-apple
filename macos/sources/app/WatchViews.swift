import RabbitEarsKit
import SwiftUI

/// A tile's or row's corner mark: a full dot while unwatched, a half dot while partly watched, none once watched.
struct WatchDot: View {
    let status: WatchStatus

    var body: some View {
        if let symbol = status.dotSymbol, let label = status.dotLabel {
            Image(systemName: symbol)
                .resizable().foregroundStyle(Theme.amber).frame(width: 10, height: 10)
                .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 2)).padding(8)
                .accessibilityLabel(label)
        }
    }
}

/// A detail screen's watched toggle, beside the star: a ring once watched, which unwatches it.
struct WatchedButton: View {
    let status: WatchStatus
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: status.buttonSymbol).foregroundStyle(Theme.amber)
        }
        .buttonStyle(SecondaryButtonStyle()).fixedSize()
        .help(status.buttonLabel)
        .accessibilityLabel(status.buttonLabel)
    }
}
