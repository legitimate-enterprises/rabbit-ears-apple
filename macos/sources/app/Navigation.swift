import AppKit
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

enum SidebarSection: Hashable {
    case home, tv, movies, music, youtube, stations
    case playlist(UID)
    case station(UID)

    /// Every profile's libraries; the server filters what a kid sees in each.
    static let libraries: [SidebarSection] = [.home, .tv, .movies, .music, .youtube, .stations]
    /// Cmd-1 to Cmd-6, in this order.
    static let numbered: [SidebarSection] = [.home, .movies, .tv, .music, .youtube, .stations]

    /// The libraries a section lists; nil for a section that always shows.
    var library: LibrarySection? {
        switch self {
        case .tv: .tv
        case .movies: .movies
        case .music: .music
        case .youtube: .youtube
        default: nil
        }
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .tv: "TV"
        case .movies: "Movies"
        case .music: "Music"
        case .youtube: "YouTube"
        case .stations: "Stations"
        case .playlist: "Playlist"
        case .station: "Station"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .tv: "tv"
        case .movies: "film"
        case .music: "music.note"
        case .youtube: "play.rectangle"
        case .playlist: "music.note.list"
        case .station, .stations: "antenna.radiowaves.left.and.right"
        }
    }
}

enum Route: Hashable {
    case item(Item.ID)
    case person(Person.ID)
    case album(UID)
    case artist(UID)
    case nowPlaying
    case playlist(UID)
    case collection(UID)
    case occasion(ActiveOccasion)
    case channel(UID)
    case video(UID)
    case station(UID)
    case preferences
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

/// Navigation shared by every browsing view: the detail stack and what is playing.
@MainActor
@Observable
final class Browser: VideoBrowser {
    var history = NavigationHistory<Route>()
    var path: [Route] {
        get { history.path }
        set { history.path = newValue }
    }
    /// One video player at a time, so what starts replaces one set aside in picture in picture.
    var playing: PlayRequest? {
        didSet { if playing != nil, tuning != nil { tuning = nil } }
    }
    /// Rises when playback ends or watch state changes, so lists show the new marks.
    var revision = 0
    /// How many of `revision`'s rises were for a change of the replica's watch states alone, which Home follows itself.
    var watchedRises = 0
    var naming: PlaylistNameRequest?
    var deleting: Playlist?
    var sharing: Playlist?
    var imaging: ImageRequest?
    var smartRules: SmartRulesRequest?
    /// Whom each channel is for, which a video's menu away from its details shows.
    var channelMarks: [UID: Audience] = [:]
    /// The rule editor a name sheet's Create with Smart on leads to, shown once that sheet is gone.
    var smartNext: SmartRulesRequest?
    /// The movies or tv station playing in the player, in place of `playing`.
    var tuning: Station? {
        didSet { if tuning != nil, playing != nil { playing = nil } }
    }
    /// The player is set aside, still playing, while picture in picture shows it.
    var pictureInPicture = false
    /// A player over the window, which takes the window's navigation.
    var playerShown: Bool { (playing != nil || tuning != nil) && !pictureInPicture }
    var editingStation: StationEditRequest?
    /// The owner's station whose playlist just changed, for Reschedule now?
    var rescheduling: Station?
    /// A refusal to show in an alert.
    var alert: String?
    var showingShortcuts = false

    func open(_ item: Item) { path.append(.item(item.id)) }
    func showSmartNext() {
        guard let next = smartNext else { return }
        smartNext = nil
        smartRules = next
    }
    func replace(with item: Item) { replace(with: .item(item.id)) }
    func replace(with route: Route) { path.replaceTop(with: route) }
    func open(person id: Person.ID) { path.append(.person(id)) }
    func open(_ route: Route) { path.append(route) }

    /// Preferences, pushed like any page, unless it is already the page or a player covers the window.
    func openPreferences() {
        guard !playerShown, path.last != .preferences else { return }
        path.append(.preferences)
    }

    func play(_ video: YouTubeVideo, from positionMs: Int64? = nil, together: WatchTogetherModel? = nil) {
        guard together == nil || !watchesTogether(video.id) else { return }
        playing = PlayRequest(item: Item(video: video), positionMs: positionMs, together: together)
    }

    func play(_ queue: VideoQueue, from positionMs: Int64? = nil) {
        playing = PlayRequest(item: queue.current, editionId: queue.editionId, positionMs: positionMs, queue: queue)
    }
}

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

/// What the menu bar's commands reach in the window's browsing.
struct Navigator {
    let browser: Browser
    let show: (SidebarSection) -> Void
    let shows: (SidebarSection) -> Bool
    let search: () -> Void
    let refresh: () -> Void
}

extension FocusedValues {
    @Entry var navigator: Navigator?
}

extension View {
    func navigation(_ navigator: Navigator) -> some View {
        modifier(HistoryGestures(browser: navigator.browser))
            .focusedSceneValue(\.navigator, navigator)
            .sheet(isPresented: Bindable(navigator.browser).showingShortcuts) { ShortcutsSheet() }
    }
}

struct NavigationCommands: Commands {
    @FocusedValue(\.navigator) private var navigator
    /// A player over the window takes no navigation.
    private var browsing: Navigator? {
        navigator.flatMap { $0.browser.playerShown ? nil : $0 }
    }

    var body: some Commands {
        // Search stands in for Find, whose Cmd-F it takes.
        CommandGroup(replacing: .textEditing) {
            Button("Search") { browsing?.search() }.keyboardShortcut("f").disabled(browsing == nil)
        }
        CommandGroup(before: .toolbar) {
            Button("Refresh") { browsing?.refresh() }.keyboardShortcut("r").disabled(browsing == nil)
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { browsing?.browser.history.back() }.keyboardShortcut("[")
                .disabled(browsing?.browser.history.canGoBack != true)
            Button("Forward") { browsing?.browser.history.forward() }.keyboardShortcut("]")
                .disabled(browsing?.browser.history.canGoForward != true)
            Divider()
            ForEach(Array(SidebarSection.numbered.enumerated()), id: \.offset) { index, section in
                Button(section.title) { browsing?.show(section) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .disabled(browsing?.shows(section) != true)
            }
        }
        CommandGroup(after: .help) {
            Button("Keyboard Shortcuts") { navigator?.browser.showingShortcuts = true }.disabled(navigator == nil)
        }
    }
}

/// Mouse buttons 4 and 5 and trackpad swipes go back and forward, and "?"
/// opens the shortcuts sheet, while the window's browsing shows. A local
/// monitor sees each event before any view does, so no view can take it.
struct HistoryGestures: ViewModifier {
    let browser: Browser
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(
                    matching: [.otherMouseDown, .swipe, .scrollWheel, .keyDown]
                ) { event in
                    // Local monitors run on the main thread, with the event.
                    nonisolated(unsafe) let event = event
                    return MainActor.assumeIsolated { handled(event) } ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    /// Whether the event was taken, so goes no further. A player over the
    /// window has hidden the toolbar and takes no history gestures.
    private func handled(_ event: NSEvent) -> Bool {
        guard !browser.playerShown else { return false }
        if event.type == .keyDown { return asksForShortcuts(event) }
        if let step = HistoryStep(event) {
            browser.history.take(step)
            return true
        }
        if event.type == .scrollWheel { track(event) }
        return false
    }

    /// "?" with no command key, unless it is typed into a text field.
    private func asksForShortcuts(_ event: NSEvent) -> Bool {
        guard event.characters == "?", event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
            !(event.window?.firstResponder is NSText), !browser.showingShortcuts
        else { return false }
        browser.showingShortcuts = true
        return true
    }

    /// Two fingers sideways, as Safari takes them, unless what is under the
    /// pointer scrolls sideways itself, as a strip of tiles does.
    private func track(_ event: NSEvent) {
        guard event.phase == .began, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
            abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 2, !scrollsSideways(under: event)
        else { return }
        let history = browser.history
        event.trackSwipeEvent(
            options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: history.canGoForward ? -1 : 0,
            max: history.canGoBack ? 1 : 0
        ) { amount, phase, _, _ in
            guard phase == .ended else { return }
            MainActor.assumeIsolated {
                if amount > 0 { browser.history.back() } else if amount < 0 { browser.history.forward() }
            }
        }
    }

    private func scrollsSideways(under event: NSEvent) -> Bool {
        guard let content = event.window?.contentView else { return false }
        var view = content.hitTest(content.convert(event.locationInWindow, from: nil))
        while let current = view {
            if let scroll = current as? NSScrollView, let document = scroll.documentView,
                document.frame.width > scroll.contentView.bounds.width + 1
            {
                return true
            }
            view = current.superview
        }
        return false
    }
}

/// The sidebar's Playlists, for an adult or once one is shared, and an adult's own Stations once
/// there is one.
struct ListsSidebarSections: View {
    let playlists: PlaylistsModel?
    let stations: StationsModel?
    let adult: Bool

    var body: some View {
        if let playlists, !playlists.playlists.isEmpty || adult {
            Section {
                ForEach(playlists.playlists, id: \.id) { playlist in
                    SidebarPlaylistRow(playlist: playlist)
                        .tag(SidebarSection.playlist(playlist.id))
                        .environment(playlists)
                }
            } header: {
                Text("Playlists")
            }
        }
        if let stations, adult, !stations.mine.isEmpty {
            Section {
                ForEach(stations.mine) { station in
                    HStack(spacing: 5) {
                        Text(station.name)
                        StatusBadges(id: nil, smart: station.smart == true, inline: true)
                    }
                    .tag(SidebarSection.station(station.id))
                }
            } header: {
                Text("Stations")
            }
        }
    }
}

/// A sidebar playlist, its right-click menu the playlist's More over the replica's place.
private struct SidebarPlaylistRow: View {
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let playlist: Playlist
    @State private var order: ContainerOrder?

    var body: some View {
        HStack(spacing: 5) {
            Text(playlist.name)
            StatusBadges(
                id: playlist.id, scope: .playlist, shared: playlist.isShared, smart: playlist.marksSmart, inline: true)
        }
        .contextMenu { PlaylistMore(playlist: playlist, order: order) }
        .task(id: "\(playlist.id)/\(browser.revision)") {
            order = await playlists.order(of: playlist, catalog: catalog, kept: true)
        }
    }
}
