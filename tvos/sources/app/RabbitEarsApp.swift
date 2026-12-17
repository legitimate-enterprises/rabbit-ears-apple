import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

@main
struct RabbitEarsApp: App {
    @State private var model: AppModel
    @State private var center: SystemNowPlayingCenter

    init() {
        // Artwork revalidates by ETag from here across launches; the default is too small to hold a library.
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 512 << 20)
        SavedTab.migrate()
        let model = AppModel(
            store: KeychainCredentialStore(), deviceName: UIDevice.current.name, platform: .tvos,
            rememberProfileByDefault: false, replicaDirectory: Replica.defaultDirectory)
        _model = State(initialValue: model)
        _center = State(initialValue: SystemNowPlayingCenter(artwork: { await model.artwork?.data($0, .poster) }))
    }

    var body: some Scene {
        WindowGroup {
            RootView(center: center)
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.amber)
                .task { await model.restore() }
                .onOpenURL { url in Task { await model.open(url) } }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    let center: SystemNowPlayingCenter

    /// The splash has faded out whole, so what is beneath can take focus.
    @State private var revealed = false

    var body: some View {
        let covering = model.launching.covering
        ZStack {
            // Disabled, the screen beneath holds no focus, so the remote moves and selects nothing there.
            // Read from the fade's start: shown in the same update as it takes focus, it never reports focus.
            screen.disabled(!revealed).accessibilityHidden(covering)
                .task(id: covering) {
                    if !covering { try? await Task.sleep(for: .seconds(LaunchPace.fadeOut)) }
                    if !Task.isCancelled { revealed = !covering }
                }
            // Up at once, so the screen beneath never shows half made; its own content fades in.
            // Faded out in place, then removed, holding focus until the screen beneath can take it.
            if covering || !revealed {
                LaunchSplash(glyph: StationGlyph.init(size:)) {
                    HStack(spacing: 28) {
                        Button("Try Again") { Task { await model.retryLibraryUpdate() } }
                            .buttonStyle(TVButtonStyle(primary: true))
                        Button("Sign out") { Task { await model.signOut() } }.buttonStyle(TVButtonStyle())
                    }
                }
                .id(model.launching.raised)
                .opacity(covering ? 1 : 0)
                .animation(covering ? nil : .easeOut(duration: LaunchPace.fadeOut), value: covering)
                .accessibilityHidden(!covering)
            }
        }
        // A PIN, a sign-out, another profile or household clears the Top Shelf at once.
        .onChange(of: shelfOwner, initial: true) { TopShelfStore.shared.keep(only: shelfOwner) }
    }

    private var shelfOwner: UID? {
        TopShelf.owner(
            phase: model.phase, active: model.activeProfile, profiles: model.profiles,
            shown: TopShelfStore.shared.shown)
    }

    @ViewBuilder private var screen: some View {
        switch model.phase {
        // The splash covers it.
        case .starting: Theme.ground.ignoresSafeArea()
        case .unreachable:
            AccountPage(name: model.serverName, encrypted: model.serverEncrypted) {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Can’t reach your server").font(.system(size: 64, weight: .bold))
                    HStack(spacing: 16) {
                        Text(model.lastServer).font(.system(size: 30)).foregroundStyle(Theme.secondary)
                        if !model.serverEncrypted { NotEncryptedTag() }
                    }
                    HStack(spacing: 28) {
                        Button("Try Again") { Task { await model.restore() } }.buttonStyle(TVButtonStyle(primary: true))
                        Button("Sign out") { Task { await model.signOut() } }.buttonStyle(TVButtonStyle())
                    }
                    .padding(.top, 20)
                }
                .padding(.leading, 120).padding(.top, 140)
            }
        case .signedOut: SignInFlow()
        case .choosingHousehold: HouseholdChoiceView()
        case .choosingProfile: WhoView()
        case .browsing:
            if model.launching.introduced || !model.launching.covering {
                MainView(center: center)
            } else {
                Theme.ground.ignoresSafeArea()
            }
        }
    }
}
