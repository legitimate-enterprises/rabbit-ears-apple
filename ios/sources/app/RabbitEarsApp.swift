import RabbitEarsKit
import SwiftUI

@main
struct RabbitEarsApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(AppContext.shared.model)
                .background(Theme.ground)
                .preferredColorScheme(.dark)
                .tint(Theme.amber)
                .task { await AppContext.shared.start() }
                .onOpenURL { url in Task { await AppContext.shared.model.open(url) } }
        }
    }
}

/// Hands a relaunch for finished background downloads to the downloader.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        // The system's handler is called once, on the main queue, when the session's events are in.
        nonisolated(unsafe) let done = completionHandler
        AppContext.shared.downloader.handleEvents { done() }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    /// The splash has faded out whole, so what is beneath can be read and tapped.
    @State private var revealed = false

    var body: some View {
        let covering = model.launching.covering
        ZStack {
            screen.accessibilityHidden(!revealed)
                .task(id: covering) {
                    if !covering { try? await Task.sleep(for: .seconds(LaunchPace.fadeOut)) }
                    if !Task.isCancelled { revealed = !covering }
                }
            // Up at once, so the screen beneath never shows half made; its own content fades in.
            // Faded out in place, then removed: a view fading as it is removed would still take
            // the taps meant for what it bares.
            if covering || !revealed {
                LaunchSplash(glyph: StationGlyph.init(size:)) {
                    Button("Try Again") { Task { await model.retryLibraryUpdate() } }
                        .buttonStyle(SecondaryButtonStyle())
                    Button("Sign out") { Task { await model.signOut() } }.buttonStyle(.plain)
                        .foregroundStyle(Theme.secondary)
                }
                .id(model.launching.raised)
                .opacity(covering ? 1 : 0)
                .animation(covering ? nil : .easeOut(duration: LaunchPace.fadeOut), value: covering)
                .allowsHitTesting(covering)
                .accessibilityHidden(!covering)
            }
        }
    }

    @ViewBuilder private var screen: some View {
        switch model.phase {
        // The splash covers it.
        case .starting: Theme.ground.ignoresSafeArea()
        case .unreachable:
            ContentUnavailableView {
                Label("Can’t reach the server", systemImage: "wifi.exclamationmark")
            } description: {
                HStack(spacing: 8) {
                    Text(model.lastServer)
                    if !model.serverEncrypted { NotEncryptedTag() }
                }
            } actions: {
                Button("Try Again") { Task { await model.restore() } }.buttonStyle(SecondaryButtonStyle())
                Button("Sign out") { Task { await model.signOut() } }.buttonStyle(.plain)
                    .foregroundStyle(Theme.secondary)
            }
            .background(Theme.ground)
        case .signedOut: SignInFlow()
        case .choosingHousehold: HouseholdChoiceView()
        case .choosingProfile: WhosWatchingView()
        case .browsing:
            if model.launching.introduced || !model.launching.covering {
                MainView()
            } else {
                Theme.ground.ignoresSafeArea()
            }
        }
    }
}
