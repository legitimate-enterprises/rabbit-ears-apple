import RabbitEarsKit
import SwiftUI

/// The app's bundled changelog, newest first: each entry's day above its
/// changes, the newest in full color and older ones dimmer. Each entry takes
/// the remote's focus, so a swipe scrolls the list to the next.
struct WhatsNewList: View {
    private let entries = Changelog.bundled()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if entries.isEmpty {
                    Block {
                        Text("Nothing here yet.").font(.system(size: 30)).foregroundStyle(Theme.secondary)
                    }
                }
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    Block {
                        Text(entry.dateText()).font(.system(size: 26)).foregroundStyle(Theme.secondary)
                            .padding(.bottom, 4)
                        ForEach(Array(entry.changes.enumerated()), id: \.offset) { _, change in
                            HStack(alignment: .firstTextBaseline, spacing: 14) {
                                Text("\u{2022}").accessibilityHidden(true)
                                Text(change)
                            }
                        }
                        .font(.system(size: 30))
                        .foregroundStyle(index == 0 ? Theme.light : Theme.synopsis)
                    }
                }
            }
            .padding(.vertical, 12)
        }
    }

    /// One entry, raised under focus.
    private struct Block<Content: View>: View {
        @FocusState private var focused: Bool
        @ViewBuilder var content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(focused ? Theme.control : .clear, in: .rect(cornerRadius: 12))
                .animation(.easeOut(duration: 0.15), value: focused)
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
        }
    }
}
