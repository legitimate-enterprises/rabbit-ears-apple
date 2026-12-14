import RabbitEarsKit
import SwiftUI

/// The chapter at `seconds` between steps to the one before and after; the name opens the list.
struct ChapterLine: View {
    let chapters: Chapters
    let seconds: Double
    let open: Bool
    let toggle: () -> Void
    let move: (_ forward: Bool) -> Void

    var body: some View {
        let line = chapters.line(at: seconds)
        HStack(spacing: 0) {
            step("chevron.left", "Previous chapter", enabled: chapters.step(from: seconds, forward: false) != nil) {
                move(false)
            }
            Button(action: toggle) {
                Text(line).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 4).frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chapters")
            .accessibilityValue(line)
            step("chevron.right", "Next chapter", enabled: chapters.step(from: seconds, forward: true) != nil) {
                move(true)
            }
        }
        .foregroundStyle(open ? Theme.ground : Theme.primary)
        .background { Capsule().fill(open ? Theme.primary : .black.opacity(0.5)).frame(height: 36) }
    }

    private func step(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold)).frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

/// Every chapter from its start, the one in play marked; `choose` runs on a pick.
struct ChapterPopup: View {
    let chapters: Chapters
    let playing: Int?
    let choose: (Double) -> Void

    var body: some View {
        PopupMenu(heading: nil, width: 300) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(0..<chapters.count, id: \.self) { index in
                            MenuRow(
                                title: chapters.label(index), trailing: Format.clock(seconds: chapters.start(index)),
                                trailingColor: Theme.synopsis, selected: index == playing
                            ) { choose(chapters.start(index)) }
                        }
                    }
                }
                // Rows are 40 pt at their fixed type size and 2 apart, so more than five scroll.
                .frame(height: min(CGFloat(chapters.count) * 42 - 2, 208))
                .onAppear { if let playing { proxy.scrollTo(playing, anchor: .center) } }
            }
        }
    }
}
