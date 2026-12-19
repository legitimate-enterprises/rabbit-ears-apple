import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A page pushed over the shell.
enum Route: Hashable {
    case item(Item.ID)
    case person(Person.ID)
    case artist(UID)
    case album(UID)
    case playlist(UID)
    case collection(UID)
    case occasion(ActiveOccasion)
    case nowPlaying
    case channel(UID)
    case video(UID)
    case preferences
    case preferencesSection(PreferencesSection)
}

extension Route {
    /// What a Resume's Details opens: the entry itself, an episode rather than its show.
    init(details entry: Resumable) {
        switch entry {
        case .item(let item): self = .item(item.id)
        case .video(let video): self = .video(video.id)
        }
    }
}

/// Navigation shared by every browsing view: the tab, the pages over it, what is playing.
@MainActor
@Observable
final class Browser: VideoBrowser {
    var tab = ShellTab.home
    var path: [Route] = []
    /// The view tab TV and Movies were left on, which each shows again on its return.
    var gridTabs: [ItemKind: GridTab] = [:]
    var playing: PlayRequest? {
        didSet { if playing == nil { returns += 1 } }
    }
    /// The movies or tv station in the station player, which a tile tunes in to directly.
    var tuning: Station? {
        didSet { if tuning == nil { returns += 1 } }
    }
    /// Counts the players' closings and the server's live changes, so a
    /// screen showing watch state or what is on reads it again.
    private(set) var returns = 0

    func changed() { returns += 1 }

    func open(_ item: Item) { path.append(.item(item.id)) }
    func replace(with item: Item) { replace(with: .item(item.id)) }
    func replace(with route: Route) { path.replaceTop(with: route) }
    func open(person id: Person.ID) { path.append(.person(id)) }
    func open(_ route: Route) { path.append(route) }
}

/// Follows the server's live events while the app is in view, loads again
/// what each says has changed, and shows the app's brief notices and the
/// Watch Together banner over the screens.
struct LiveUpdates: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var focusScope
    let catalog: CatalogModel?
    let playlists: PlaylistsModel?
    let browser: Browser

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            // Shown with the screens, which the focus prefers, so the banner never takes it unasked.
            if catalog != nil { TogetherBanner(browser: browser) }
            content.prefersDefaultFocus(in: focusScope)
        }
        .focusScope(focusScope)
        .task(id: "\(catalog.map { ObjectIdentifier($0).hashValue } ?? 0)/\(scenePhase == .background)") {
            await model.followLive(catalog, inView: scenePhase != .background)
        }
        .task(id: "\(model.activeProfile?.id.description ?? "")/\(scenePhase == .background)") {
            await model.followWatchTogethers(inView: scenePhase != .background)
        }
        // A playlist's tile and page show how much of it is watched.
        .rereadingOnWatch { await playlists?.load() }
        .onChange(of: model.live.stations) { browser.changed() }
        .onChange(of: model.live.playlists) {
            browser.changed()
            Task { await playlists?.load() }
        }
        .overlay(alignment: .bottom) {
            if let notice = model.live.notice {
                Text(notice).font(.system(size: 29, weight: .semibold)).padding(.horizontal, 32)
                    .frame(height: 72).background(.black.opacity(0.8), in: .capsule).padding(.bottom, 80)
            }
        }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    /// The system's Now Playing and remote commands; the app makes one.
    let center: SystemNowPlayingCenter
    @State private var catalog: CatalogModel?
    @State private var music: MusicPlayer?
    /// Outlives every player: a new one knows no network path until its monitor first reports.
    @State private var capabilities = SystemCapabilities()
    @State private var playlists: PlaylistsModel?
    @State private var collections: CollectionsModel?
    @State private var stations: StationsModel?
    @State private var browser = Browser()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let catalog {
                NavigationStack(path: $browser.path) {
                    ShellView()
                        .navigationDestination(for: Route.self) { route in
                            Group {
                                switch route {
                                // Keyed by its id, so a page replaced in place starts empty
                                // instead of showing the last one's details.
                                case .item(let id): DetailView(id: id, capabilities: capabilities).id(id)
                                case .person(let id): PersonView(id: id)
                                case .artist(let id): ArtistView(id: id)
                                case .album(let id): AlbumView(id: id)
                                case .playlist(let id): PlaylistView(id: id)
                                case .collection(let id): CollectionView(id: id)
                                case .occasion(let occasion): OccasionView(occasion: occasion)
                                case .nowPlaying: NowPlayingView()
                                case .channel(let id): ChannelView(id: id)
                                case .video(let id): VideoDetailView(id: id, capabilities: capabilities).id(id)
                                case .preferences: PreferencesView()
                                case .preferencesSection(let section): PreferencesSectionView(section: section)
                                }
                            }
                            // The player is its own.
                            .modifier(ChipCorner(shown: route != .nowPlaying))
                        }
                }
                .environment(catalog)
                .environment(music)
                .environment(playlists).environment(collections).environment(stations)
                .fullScreenCover(item: $browser.playing) { request in
                    if let client = model.client, let endpoint = model.endpoint, let profile = model.activeProfile {
                        HandoffGate(request: request, client: client, profileId: profile.id, browser: browser) {
                            browser.playing = nil
                        } player: {
                            PlayerScreen(
                                request: request, client: client, endpoint: endpoint, profileId: profile.id,
                                capabilities: capabilities, close: { browser.playing = nil }
                            )
                            .environment(catalog)
                        }
                        .environment(browser)
                        .environment(model)
                        // Rebuilt too for the answer to the handoff prompt, which plays the same title another way.
                        .id(HandoffGate<PlayerScreen>.identity(request))
                        .onAppear { Task { await music?.pause() } }
                    }
                }
                .alert(music?.alert ?? "", isPresented: alerting) { Button("OK") {} }
                .stationCover(browser: browser, music: music, capabilities: capabilities)
                .onChange(of: browser.playing == nil && browser.tuning == nil) { _, free in
                    // The remote drives the music only while no video or station is open.
                    if free { music?.attach(center) } else { music?.detach() }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.ground)
            }
        }
        .environment(browser)
        .modifier(LiveUpdates(catalog: catalog, playlists: playlists, browser: browser)).launchReports(catalog)
        // A link's details replace a player that covers them.
        .followingLinks(catalog, browser: browser) { item in
            (browser.playing, browser.tuning) = (nil, nil)
            browser.open(item)
        }
        // The profile too is read again on return, for a Hide kids' content changed on another device.
        .task(id: "\(model.activeProfile?.id.description ?? "")/\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            await model.reload()
            await model.loadLibrarySections()
        }
        // Hide kids' content, changed here or on another device, changes what the server lists.
        .onChange(of: model.activeProfile?.hideKidsContent == true) {
            Task {
                await catalog?.profileChanged(model.activeProfile)
                await collections?.load()
                await playlists?.load()
            }
        }
        .task(id: model.activeProfile?.id) {
            guard let client = model.client, let sync = model.sync, let endpoint = model.endpoint,
                let profile = model.activeProfile
            else { return }
            browser.path = []
            browser.tab = .home
            browser.gridTabs = [:]
            browser.tuning = nil
            await music?.stop()
            let player = MusicPlayer(
                client: client, endpoint: endpoint, profileId: profile.id, output: AVAudioOutput(),
                capabilities: capabilities)
            player.attach(center)
            music = player
            let lists = PlaylistsModel(
                client: client, replica: sync.replica, queue: sync.queue, profileId: profile.id,
                adult: profile.kind == .adult)
            playlists = lists
            collections = CollectionsModel(replica: sync.replica, profileId: profile.id)
            stations = StationsModel(
                client: client, replica: sync.replica, queue: sync.queue, profileId: profile.id)
            let next = CatalogModel(
                client: client, replica: sync.replica, queue: sync.queue, profileId: profile.id,
                hidingKids: profile.hideKidsContent == true)
            catalog = next
            await next.load()
            await collections?.load()
            // A kid's Playlists tabs show only once something is shared with them.
            await lists.load()
        }
        .onDisappear { Task { await music?.stop() } }
    }

    private var alerting: Binding<Bool> {
        Binding(get: { music?.alert != nil }, set: { if !$0 { music?.alert = nil } })
    }
}

/// The top bar over the current tab. Moving focus along the bar switches
/// tabs, as the system tab bar does.
struct ShellView: View {
    @Environment(AppModel.self) private var model
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    @FocusState private var focus: ShellTab?
    @FocusState private var searchField: Bool
    @State private var profileMenu = false
    /// Counts choices of the tab in view, each of which starts its section over.
    @State private var restarts = 0

    var body: some View {
        ZStack(alignment: .top) {
            content.id(restarts)
            HStack(spacing: 4) {
                ForEach(ShellTab.allCases.filter(shows), id: \.self) { tab in
                    Button {
                        browser.tab = tab
                        // Moving along the bar only shows a section; choosing it starts it over, or goes on to type
                        // in Search.
                        if tab == .search { searchField = true } else { restart(tab) }
                    } label: {
                        HStack(spacing: 10) {
                            if tab == .search { Image(systemName: "magnifyingglass") }
                            Text(tab.title)
                        }
                    }
                    .buttonStyle(TabButtonStyle(current: tab == browser.tab))
                    .accessibilityIdentifier("section-\(tab)")
                    .accessibilityAddTraits(tab == browser.tab ? .isSelected : [])
                    .focused($focus, equals: tab)
                }
            }
            .padding(6)
            .background(Theme.bar, in: .capsule)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                if let profile = model.activeProfile {
                    Button {
                        profileMenu = true
                    } label: {
                        Avatar(account: profile, size: 68)
                    }
                    .buttonStyle(AvatarButtonStyle())
                    .accessibilityLabel("Profile: \(profile.name)")
                }
            }
            .overlay(alignment: .leading) { NowPlayingChip() }
            // Full width, so Up from anywhere below reaches the bar, on the tab in view.
            .focusSection()
            .defaultFocus($focus, browser.tab, priority: .userInitiated)
            .padding(Theme.safeArea)
        }
        .background(Theme.ground)
        .ignoresSafeArea()
        .defaultFocus($focus, browser.tab)
        .onChange(of: focus) { if let focus { browser.tab = focus } }
        .onChange(of: model.librarySections) { if !shows(browser.tab) { browser.tab = .home } }
        .confirmationDialog(model.activeProfile?.name ?? "", isPresented: $profileMenu) {
            Button("Switch profile") { Task { await model.switchProfile() } }
            Button("Preferences") { browser.open(.preferences) }
            Button("Sign out", role: .destructive) { Task { await model.signOut() } }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func shows(_ tab: ShellTab) -> Bool {
        tab.library.map { model.librarySections.contains($0) } ?? true
    }

    /// Back to the section's first view, at its top.
    private func restart(_ tab: ShellTab) {
        restarts += 1
        switch tab {
        case .tv: browser.gridTabs[.show] = nil
        case .movies: browser.gridTabs[.movie] = nil
        case .music: UserDefaults.standard.removeObject(forKey: SavedTab.music)
        case .youTube: UserDefaults.standard.removeObject(forKey: SavedTab.youTube)
        case .home, .search: break
        }
    }

    @ViewBuilder
    private var content: some View {
        if catalog.loaded, let error = catalog.error, catalog.catalog.items.isEmpty {
            VStack(spacing: 30) {
                Text("Can’t load the library").font(.system(size: 48, weight: .bold))
                Text(error).font(.system(size: 30)).foregroundStyle(Theme.secondary)
                Button("Try Again") { Task { await catalog.load() } }.buttonStyle(TVButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !catalog.loaded {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch browser.tab {
            case .home: HomeView()
            case .tv: GridView(kind: .show)
            case .movies: GridView(kind: .movie)
            case .search: SearchView(field: $searchField)
            case .music: MusicScreen()
            case .youTube: YouTubeScreen()
            }
        }
    }
}

/// Space the top bar takes over a tab's content.
let shellTop: CGFloat = 168
