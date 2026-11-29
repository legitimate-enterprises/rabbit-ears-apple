import RabbitEarsKit
import SwiftUI

/// The chapter at `seconds` between steps to the one before and after; the
/// name opens the list, where choosing a chapter plays from its start.
struct ChapterLine: View {
    let chapters: Chapters
    let seconds: Double
    let move: (_ forward: Bool) -> Void
    let choose: (Double) -> Void

    var body: some View {
        let line = chapters.line(at: seconds)
        let playing = chapters.index(at: seconds)
        HStack(spacing: 0) {
            step("chevron.left", "Previous chapter", enabled: chapters.step(from: seconds, forward: false) != nil) {
                move(false)
            }
            Menu {
                ForEach(0..<chapters.count, id: \.self) { index in
                    Button {
                        choose(chapters.start(index))
                    } label: {
                        Label(
                            "\(chapters.label(index))  \(Format.clock(seconds: chapters.start(index)))",
                            systemImage: index == playing ? "checkmark" : "")
                    }
                }
            } label: {
                Text(line).font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.horizontal, 4)
                    .frame(height: 30)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Chapters")
            .accessibilityValue(line)
            step("chevron.right", "Next chapter", enabled: chapters.step(from: seconds, forward: true) != nil) {
                move(true)
            }
        }
        .background(.black.opacity(0.5), in: .capsule)
    }

    private func step(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).frame(width: 36, height: 30)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

extension Chapters {
    /// Where a chapter step from `seconds` goes, as Shift with an arrow
    /// does: nil where the step has nowhere to go, and 30 s either way for
    /// a title without chapters.
    func step(from seconds: Double, forward: Bool) -> Double? {
        if isEmpty { return max(0, seconds + (forward ? 30 : -30)) }
        return forward ? next(after: seconds) : previous(before: seconds)
    }
}
