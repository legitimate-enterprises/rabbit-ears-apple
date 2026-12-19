import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

extension AppModel {
    var isAdult: Bool { activeProfile?.kind == .adult }
    var musicModel: MusicModel? {
        guard let client, let sync, let activeProfile else { return nil }
        return MusicModel(client: client, replica: sync.replica, profileId: activeProfile.id)
    }

    var youtubeModel: YouTubeModel? {
        guard let client, let sync, let activeProfile else { return nil }
        return YouTubeModel(client: client, replica: sync.replica, queue: sync.queue, profileId: activeProfile.id)
    }
}

extension View {
    /// On each page, not around the stack: a pushed page fills the detail column over anything beside the stack.
    fileprivate func miniPlayer(_ music: MusicPlayer?, _ audio: AVAudioOutput?) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).safeAreaInset(edge: .bottom, spacing: 0) {
            if let music, let audio { MiniPlayer(audio: audio).environment(music) }
        }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(MainWindowState.self) private var app
    let nowPlaying: SystemNowPlayingCenter
    /// Hands each profile's player to a test, which has no other way to play.
    var entered: (MusicPlayer) -> Void = { _ in }
    @State private var section = SidebarSection.home
    /// Where each section not in view was left, shown again on its return.
    @State private var histories = SectionHistories<SidebarSection, Route>()
    @State private var catalog: CatalogModel?
    /// Outlives every player: a new one knows no network path until its monitor first reports.
    @State private var capabilities = SystemCapabilities()
    @State private var playlists: PlaylistsModel?
    @State private var collections: CollectionsModel?
    @State private var stations: StationsModel?
    @State var browser = Browser()
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    /// The name a playlist or station shown at the root gives itself, for the back button.
    @State private var rootTitle: String?
    @State private var prompt = DownloadPrompt()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            NavigationSplitView {
                sidebar
            } detail: {
                NavigationStack(path: $browser.path) {
                    Group {
                        if let catalog, catalog.loaded {
                            content(catalog)
                        } else {
                            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .miniPlayer(music, audio)
                    .navigationDestination(for: Route.self) { route in
                        if let catalog {
                            RouteDestination(route: route, capabilities: capabilities)
                                .environment(catalog).environment(music).environment(playlists)
                                .environment(collections).environment(stations)
                                .page(route, in: browser, root: rootTitle ?? section.title)
                                .miniPlayer(music, audio)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { TogetherBanner() }
            .searchable(text: $search, placement: .toolbar, prompt: "Search")
            .searchFocused($searchFocused)
            .toolbar(browser.playerShown ? .hidden : .automatic, for: .windowToolbar)
            players
        }
        .environment(browser)
        .downloadPrompt(prompt, store: model.downloads)
        // In view, the downloads catch up: watch changes made offline go up, then what is new comes down.
        .task(id: "\(model.activeProfile?.id.description ?? "")/\(scenePhase == .active)") {
            guard scenePhase == .active, let profile = model.activeProfile?.id else { return }
            Task {
                // The profile too, for a Hide kids' content changed on another device.
                await model.reload()
                await model.loadLibrarySections()
            }
            await model.downloads?.sync(profile: profile)
        }
        .task(id: "\(model.activeProfile?.id.description ?? "")/\(browser.revision)") {
            guard model.isAdult, let channels = try? await model.youtubeModel?.channels() else { return }
            browser.channelMarks = Dictionary(channels.map { ($0.id, $0.shownAudience.value1) }) { first, _ in first }
        }
        .background(Theme.ground)
        .sheet(item: $browser.naming, onDismiss: browser.showSmartNext) { request in
            if let playlists { PlaylistNameSheet(request: request).environment(playlists).environment(browser) }
        }
        .sheet(
            item: $browser.sharing, onDismiss: { Task { await playlists?.load() } },
            content: { playlist in
                if let playlists {
                    PlaylistShareSheet(model: playlists.shares(of: playlist.id), name: playlist.name)
                }
            }
        )
        .confirmationDialog(
            "Delete “\(browser.deleting?.name ?? "")”?", isPresented: deleteBinding, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let doomed = browser.deleting {
                    Task {
                        if await playlists?.delete(doomed) == false { browser.alert = playlists?.error }
                    }
                }
            }
        } message: {
            Text("Everything in it stays in your libraries.")
        }
        .editionQuestion(playlists)
        .imageSheet(browser: browser, client: playlists?.client ?? stations?.client, playlists: playlists)
        .sheet(item: $browser.editingStation) { request in
            if let stations {
                StationEditor(request: request).environment(stations).environment(playlists).environment(browser)
            }
        }
        .rescheduleQuestion($browser.rescheduling, stations) { browser.revision += 1 }
        .modifier(LiveUpdates(catalog: catalog, stations: stations, playlists: playlists, browser: browser))
        // A link's details replace a player that covers them.
        .followingLinks(catalog, browser: browser) { item in
            (browser.playing, browser.tuning) = (nil, nil)
            browser.open(item)
        }
        .launchReports(catalog)
        .alert(
            browser.alert ?? "",
            isPresented: Binding(get: { browser.alert != nil }, set: { if !$0 { browser.alert = nil } })
        ) {
            Button("OK") { browser.alert = nil }
        }
        .smartRulesSheet(browser: browser, playlists: playlists)
        .onChange(of: section) { old, new in browser.history = histories.leave(old, with: browser.history, for: new) }
        .onChange(of: browser.playing == nil && browser.tuning == nil) { _, free in
            // Video and music share the speakers and the system's transport; a video or station takes both.
            guard let music else { return }
            if free { return music.attach(nowPlaying) }
            music.detach()
            Task { await music.pause() }
        }
        .onChange(of: playlists?.playlists) {
            if case .playlist(let id) = section, playlists?.playlists.contains(where: { $0.id == id }) == false {
                section = .home
            }
        }
        .onChange(of: model.librarySections) { if !shows(section) { section = .home } }
        .onChange(of: stations?.mine) {
            if case .station(let id) = section, stations?.mine.contains(where: { $0.id == id }) == false {
                section = .home
            }
        }
        .navigation(navigator)
        .onReceive(NotificationCenter.default.publisher(for: .playNext)) { note in
            if let id = note.object as? Item.ID, let catalog, let next = catalog.catalog.item(id) {
                browser.play(next, in: catalog.catalog, from: 0)
            }
        }
        .task(id: model.activeProfile?.id) { await enter() }
        // Cmd-, opens the window first when it is closed, so the request may come before the window.
        .onChange(of: app.preferencesRequested, initial: true) { _, requested in
            guard requested else { return }
            app.preferencesRequested = false
            browser.openPreferences()
        }
        // Hide kids' content, changed here or on another device, changes what the server lists.
        .onChange(of: model.activeProfile?.hideKidsContent == true) {
            Task {
                await catalog?.profileChanged(model.activeProfile)
                await collections?.load()
                await playlists?.load()
            }
        }
        // Still browsing, the window has closed, and its music plays on.
        .onDisappear {
            guard model.phase != .browsing else { return }
            app.preferencesRequested = false
            Task { await app.endMusic() }
        }
    }

    /// Kept in the window while picture in picture sets one aside, still
    /// playing, so the window can be browsed.
    private var players: some View {
        ZStack {
            if let request = browser.playing, let catalog, let client = model.client, let endpoint = model.endpoint,
                let profile = model.activeProfile
            {
                PictureInPictureHost(aside: $browser.pictureInPicture, musicPlaying: music?.playing == true) { pip in
                    HandoffGate(request: request, client: client, profileId: profile.id, browser: browser) {
                        browser.playing = nil
                    } player: {
                        PlayerScreen(
                            request: request, client: client, endpoint: endpoint, profileId: profile.id,
                            capabilities: capabilities, pip: pip, nowPlaying: nowPlaying,
                            close: { browser.playing = nil }
                        )
                        .environment(catalog)
                    }
                    .id(HandoffGate<PlayerScreen>.identity(request))
                }
                // A new request is a new player, even of the title set aside.
                .id(request.id)
            }
            if let station = browser.tuning, let client = model.client, let replica = model.sync?.replica,
                let endpoint = model.endpoint, let profile = model.activeProfile
            {
                PictureInPictureHost(aside: $browser.pictureInPicture, musicPlaying: music?.playing == true) { pip in
                    StationPlayerScreen(
                        station: station, client: client, replica: replica, endpoint: endpoint, profileId: profile.id,
                        capabilities: capabilities, pip: pip, nowPlaying: nowPlaying, close: { browser.tuning = nil }
                    )
                }
                .id(station.id)
            }
        }
        .opacity(browser.pictureInPicture ? 0 : 1)
        .allowsHitTesting(!browser.pictureInPicture)
        .accessibilityHidden(browser.pictureInPicture)
    }

    /// Choosing the section in view again goes back to its first page.
    private func choose(_ next: SidebarSection) {
        if next == section { browser.history.reset() } else { section = next }
    }

    private func shows(_ section: SidebarSection) -> Bool {
        section.library.map { model.librarySections.contains($0) } ?? true
    }

    private var navigator: Navigator {
        Navigator(
            browser: browser, show: choose, shows: shows, search: { searchFocused = true },
            refresh: { Task { await model.pull { browser.revision += 1 } } })
    }

    /// Builds what one profile browses with; a kid gets only the playlists shared with them and no
    /// stations of their own.
    private func enter() async {
        if app.musicProfile != model.activeProfile?.id { await app.endMusic() }
        playlists = nil
        collections = nil
        browser.tuning = nil
        guard let client = model.client, let sync = model.sync, let endpoint = model.endpoint,
            let profile = model.activeProfile
        else { return }
        let next = CatalogModel(
            client: client, replica: sync.replica, queue: sync.queue, profileId: profile.id,
            hidingKids: profile.hideKidsContent == true)
        catalog = next
        let sets = CollectionsModel(replica: sync.replica, profileId: profile.id)
        collections = sets
        let tuned = StationsModel(client: client, replica: sync.replica, queue: sync.queue, profileId: profile.id)
        stations = tuned
        Task { await sets.load() }
        let player: MusicPlayer
        if let music {
            player = music
        } else {
            let output = AVAudioOutput()
            output.player.volume = Volume.stored
            player = MusicPlayer(
                client: client, endpoint: endpoint, profileId: profile.id, output: output,
                capabilities: capabilities)
            app.keep(player, output, for: profile.id)
        }
        player.attach(nowPlaying)
        entered(player)
        let lists = PlaylistsModel(
            client: client, replica: sync.replica, queue: sync.queue, profileId: profile.id,
            adult: profile.kind == .adult)
        playlists = lists
        Task { await lists.load() }
        if profile.kind == .adult {
            Task { await tuned.loadMine() }
        }
        await next.load()
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { browser.deleting != nil }, set: { if !$0 { browser.deleting = nil } })
    }

    private var sidebar: some View {
        List(selection: Binding(get: { section }, set: choose)) {
            ForEach(SidebarSection.libraries.filter(shows), id: \.self) {
                Label($0.title, systemImage: $0.icon).tag($0)
            }
            ListsSidebarSections(playlists: playlists, stations: stations, adult: model.isAdult)
                .environment(catalog).environment(music)
        }
        // A bar, so the rows scroll above it and fade out under its edge rather than drawing through it.
        .safeAreaBar(edge: .bottom) { ProfileMenu().environment(catalog).padding(12) }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
    }

    @ViewBuilder
    private func content(_ catalog: CatalogModel) -> some View {
        Group {
            if let error = catalog.error, catalog.catalog.items.isEmpty {
                ContentUnavailableView {
                    Label("Can’t load the library", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again") { Task { await catalog.load() } }.buttonStyle(SecondaryButtonStyle())
                }
            } else {
                browse
            }
        }
        .environment(catalog)
        .environment(music)
        .environment(playlists)
        .environment(collections)
        .environment(stations)
        .navigationTitle(section.title)
        .onPreferenceChange(PageTitle.self) { title in MainActor.assumeIsolated { rootTitle = title } }
    }

    @ViewBuilder
    private var browse: some View {
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        switch section {
        case .youtube: YouTubeScreen(search: search)
        case _ where searching: SearchView(search: search)
        case .stations: StationsScreen()
        case .music: MusicScreen()
        case .playlist(let id): PlaylistScreen(id: id)
        case .station(let id): StationScreen(id: id)
        case .home: HomeView()
        case .tv: GridView(kind: .show)
        case .movies: GridView(kind: .movie)
        }
    }
}

extension MainView {
    private var music: MusicPlayer? { app.music }
    private var audio: AVAudioOutput? { app.audio }
}

/// The screen a pushed route shows.
private struct RouteDestination: View {
    let route: Route
    let capabilities: SystemCapabilities

    var body: some View {
        switch route {
        // Keyed by its id, so a page replaced in place starts empty instead of showing the last one's details.
        case .item(let id): DetailView(id: id, capabilities: capabilities).id(id)
        case .person(let id): PersonView(id: id)
        case .video(let id): VideoScreen(id: id, capabilities: capabilities).id(id)
        case .station(let id): StationScreen(id: id)
        case .channel(let id): ChannelScreen(id: id)
        default: library
        }
    }

    @ViewBuilder private var library: some View {
        switch route {
        case .album(let id): AlbumScreen(id: id)
        case .artist(let id): ArtistScreen(id: id)
        case .nowPlaying: NowPlayingScreen()
        case .playlist(let id): PlaylistScreen(id: id)
        case .collection(let id): CollectionScreen(id: id)
        case .occasion(let occasion): OccasionScreen(occasion: occasion)
        case .preferences: PreferencesView()
        default: EmptyView()
        }
    }
}
