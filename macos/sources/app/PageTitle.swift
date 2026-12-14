import SwiftUI

/// A page's name, for the window title and the back button of the page after it.
struct PageTitle: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}

extension View {
    func pageTitle(_ title: String) -> some View {
        navigationTitle(title).preference(key: PageTitle.self, value: title)
    }

    /// A pushed page: its back button stands in for the stack's, and its title is kept for the page after it.
    func page(_ route: Route, in browser: Browser, root: String) -> some View {
        navigationBarBackButtonHidden()
            .toolbar { ToolbarItem(placement: .navigation) { BackButton(root: root) } }
            .onPreferenceChange(PageTitle.self) { title in
                MainActor.assumeIsolated {
                    if let title, !title.isEmpty { browser.history.titles[route] = title }
                }
            }
    }
}

/// Back, labeled with the page it returns to. Forward is the Go menu's,
/// Cmd-] and mouse button 5.
struct BackButton: View {
    @Environment(Browser.self) private var browser
    let root: String

    var body: some View {
        if let title = browser.history.backTitle(root: root) {
            Button {
                browser.history.back()
            } label: {
                Label {
                    Text(title).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 180, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                } icon: {
                    Image(systemName: "chevron.left")
                }
                .labelStyle(.titleAndIcon)
            }
            .help("Back to \(title)")
            .accessibilityLabel("Back to \(title)")
        }
    }
}
