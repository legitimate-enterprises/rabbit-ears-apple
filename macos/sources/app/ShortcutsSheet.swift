import SwiftUI

struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private static let groups: [(String, [(String, String)])] = [
        (
            "Anywhere",
            [
                ("⌘F", "Search"), ("⌘R", "Refresh"), ("⌘[", "Back"), ("⌘]", "Forward"), ("⌘1", "Home"),
                ("⌘2", "Movies"),
                ("⌘3", "TV"), ("⌘4", "Music"), ("⌘5", "YouTube"), ("⌘6", "Stations"), ("?", "Keyboard shortcuts"),
            ]
        ),
        (
            "Player",
            [
                ("Space", "Play or pause"), ("← →", "Skip back or forward"), ("↑ ↓", "Volume"),
                ("F", "Full screen"), ("M", "Mute"), ("C", "Next subtitles"), ("Esc", "Close the player"),
            ]
        ),
        ("Library", [("⌃⌥⌘1, 2, …", "Sort by, in the View menu's order")]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Keyboard shortcuts").font(.system(size: 17, weight: .bold))
            ForEach(Self.groups, id: \.0) { group, rows in
                VStack(alignment: .leading, spacing: 6) {
                    Heading(text: group).foregroundStyle(Theme.secondary)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        ForEach(rows, id: \.0) { key, does in
                            GridRow {
                                Text(key).monospaced()
                                Text(does)
                            }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onExitCommand { dismiss() }
    }
}
