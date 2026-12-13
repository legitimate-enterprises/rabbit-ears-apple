import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Play/Resume with what it plays beside it, then the icon buttons. A wide iPad keeps them on one row; a phone
/// gives Play and its span the first row and starts the icons on the second, each row centered.
struct ControlRow<Play: View, Icons: View>: View {
    @Environment(\.shellLayout) private var layout
    /// `S4 E7 · Episode title` or `4 of 27 · Captain Marvel`, one line, truncated.
    var span: String?
    /// A wide iPad's row starts at the leading edge under a leading heading, else it is centered.
    var leading = false
    @ViewBuilder var play: Play
    @ViewBuilder var icons: Icons

    var body: some View {
        if layout.wide {
            HStack(spacing: 10) {
                play.fixedSize()
                if let span { SpanText(span: span).layoutPriority(-1) }
                icons
            }
            .frame(maxWidth: .infinity, alignment: leading ? .leading : .center)
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    play.fixedSize()
                    if let span { SpanText(span: span) }
                }
                HStack(spacing: 10) { icons }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// A span's place in the container stands out from the title after it.
private struct SpanText: View {
    let span: String

    var body: some View {
        let parts = span.split(separator: " · ", maxSplits: 1).map(String.init)
        Group {
            if parts.count == 2 {
                Text("\(Text(parts[0]).fontWeight(.semibold).foregroundStyle(Theme.primary)) · \(parts[1])")
            } else {
                Text(span)
            }
        }
        .font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.tail)
    }
}

/// Play or Resume, sized to its label.
struct PlayButton: View {
    let label: String
    /// What it plays, which offline plays only from this device.
    var id: UID?
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(label, systemImage: "play.fill") }
            .buttonStyle(PrimaryButtonStyle()).needsServer(.play, id)
    }
}

/// Shuffle on a container: an icon alone.
struct ShuffleButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "shuffle") }
            .buttonStyle(.icon).accessibilityLabel("Shuffle")
    }
}

extension View {
    /// Watch together on the item a container page plays, while the page shows; its start plays that item.
    func together(
        on itemId: UID?, _ model: Binding<WatchTogetherModel?>,
        start: @escaping (WatchTogetherModel, Int64) -> Void
    ) -> some View {
        modifier(TogetherHost(itemId: itemId, model: model, start: start))
    }
}

private struct TogetherHost: ViewModifier {
    @Environment(AppModel.self) private var app
    let itemId: UID?
    @Binding var model: WatchTogetherModel?
    let start: (WatchTogetherModel, Int64) -> Void

    func body(content: Content) -> some View {
        content.task(id: itemId) {
            model = nil
            guard let itemId, let watch = app.watchTogether(itemId: itemId) else { return }
            watch.onStart = { [weak watch] ms in if let watch { start(watch, ms) } }
            model = watch
            await watch.run()
        }
    }
}
