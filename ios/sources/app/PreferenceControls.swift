import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A setting's name with a line on what it does.
struct SettingText: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15, weight: .semibold))
            if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
        }
    }
}

/// The server's profile colors to pick one from.
struct ColorSwatches: View {
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(ProfilePalette.colors.enumerated()), id: \.element) { index, hex in
                let chosen = selected?.uppercased() == hex
                Button {
                    pick(hex)
                } label: {
                    Circle().fill(Color(hex: ProfilePalette.rgb(hex) ?? 0)).frame(width: 32, height: 32)
                        .overlay(Circle().stroke(.white, lineWidth: chosen ? 3 : 0))
                        .frame(width: 36, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(index + 1)")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}
