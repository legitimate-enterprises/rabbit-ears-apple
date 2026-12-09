import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// On an iPad, the tab bar that turns into a sidebar, with the profile at the sidebar's foot.
struct PadSidebar: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.tabViewStyle(.sidebarAdaptable).tabViewSidebarBottomBar { SidebarProfile() }
        } else {
            content
        }
    }
}

/// Shows the sidebar as the layout turns to the sidebar's and hides it as it turns away; between
/// those changes it stays as the person left it. SwiftUI's TabView has no say in this, so the tab bar
/// controller it runs on is told.
struct SidebarShown: UIViewControllerRepresentable {
    let shown: Bool

    final class Coordinator {
        var applied: Bool?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.applied != shown else { return }
        // Not in the hierarchy until after this first update.
        DispatchQueue.main.async {
            guard let tabs = controller.tabBarController else { return }
            tabs.sidebar.isHidden = !shown
            coordinator.applied = shown
        }
    }
}

extension EnvironmentValues {
    @Entry var shellLayout = ShellLayout.phone
}

struct ProfileActions: View {
    @Environment(AppModel.self) private var model
    @Environment(Browser.self) private var browser

    var body: some View {
        Button("Switch profile", systemImage: "person.2") { Task { await model.switchProfile() } }
        if model.activeProfile?.kind == .adult {
            Button("Preferences", systemImage: "paintpalette") { browser.open(.preferences) }
        }
        Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
            Task { await model.signOut() }
        }
    }
}

/// The sidebar's foot: the profile's picture and name, opening the profile's menu.
private struct SidebarProfile: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let profile = model.activeProfile {
            Menu {
                ProfileActions()
            } label: {
                HStack(spacing: 12) {
                    Avatar(account: profile, size: 28)
                    Text(profile.name).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.primary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).frame(height: 44).contentShape(.rect)
            }
            .accessibilityLabel("Profile: \(profile.name)")
        }
    }
}
