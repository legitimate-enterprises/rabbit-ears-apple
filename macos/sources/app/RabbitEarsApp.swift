import RabbitEarsKit
import SwiftUI

@main
struct RabbitEarsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var app = MainWindowState()
    @State private var nowPlaying: SystemNowPlayingCenter

    init() {
        // Artwork revalidates by ETag from here across launches; the default is too small to hold a library.
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 512 << 20)
        SavedTab.migrate()
        let store = KeychainCredentialStore()
        // The UI test starts from Sign in whatever this Mac remembers.
        if CommandLine.arguments.contains("--signed-out") { store.token = nil }
        let capabilities = SystemCapabilities()
        let downloads = DownloadStore(downloader: URLSessionDownloader(), facts: { capabilities.facts() })
        let model = AppModel(
            store: store, deviceName: Host.current().localizedName ?? "Mac", downloads: downloads,
            replicaDirectory: Replica.defaultDirectory)
        _model = State(initialValue: model)
        // The system's command center is process-wide, so the app makes the one center.
        _nowPlaying = State(initialValue: SystemNowPlayingCenter { await model.artwork?.data($0, .poster) })
        // Once per launch, not per window: the window opened again keeps the profile it closed on.
        Task { await model.restore() }
    }

    var body: some Scene {
        // One window: the model and its player belong to the app, so a second window would drive the same playback.
        Window(model.serverName, id: "main") {
            RootView(nowPlaying: nowPlaying)
                .environment(model)
                .environment(app)
                .frame(minWidth: 900, minHeight: 600)
                .background(Theme.ground)
                .preferredColorScheme(.dark)
                .tint(Theme.amber)
                .onOpenURL { url in Task { await model.open(url) } }
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            NavigationCommands()
            SortCommands(model: model)
            PreferencesCommands(model: model, app: app)
        }
        .windowToolbarStyle(.unified)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    let nowPlaying: SystemNowPlayingCenter

    /// The splash has faded out whole, so what is beneath can be read and clicked.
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
            // the clicks meant for what it bares.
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
        case .starting: Theme.ground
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
                MainView(nowPlaying: nowPlaying)
            } else {
                Theme.ground
            }
        }
    }
}
