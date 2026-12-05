import RabbitEarsKit
import SwiftUI

/// The app's bundled changelog, newest first: each entry's day above its
/// changes, the newest in full color and older ones dimmer.
struct WhatsNewPage: View {
    private let entries = Changelog.bundled()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if entries.isEmpty {
                    Text("Nothing here yet.").font(.system(size: 15)).foregroundStyle(Theme.secondary)
                }
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.dateText()).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            .padding(.bottom, 2)
                        ForEach(Array(entry.changes.enumerated()), id: \.offset) { _, change in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\u{2022}").accessibilityHidden(true)
                                Text(change)
                            }
                        }
                        .font(.system(size: 15))
                        .foregroundStyle(index == 0 ? Theme.primary : Theme.synopsis)
                    }
                }
            }
            .padding(EdgeInsets(top: 16, leading: 20, bottom: 24, trailing: 20))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .preferencesPage("What\u{2019}s new")
    }
}
