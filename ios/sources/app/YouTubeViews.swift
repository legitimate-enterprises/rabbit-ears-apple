import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct YouTubeScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Services.self) private var services
    /// A stored Unwatched reads as Videos.
    @AppStorage(SavedTab.youTube) private var stored = YouTubeTab.videos
    /// Playlists or Stations in place of the board's tabs.
    @State private var lists: YouTubeView?

    private var page: YouTubeView { lists ?? .board(stored.tab) }
    @State private var channels: [YouTubeChannel]?
    @State private var shownVideos: Int?
    @State private var selection = Selection()
    @Environment(Browser.self) private var browser
    @State private var reloader = Reloader()

    var body: some View {
        let list: LibraryList = page == .board(.channels) ? .channels : .videos
        let filters = app.filters(list)
        let shownChannels = channels?.matching(filters)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ControlledTabs(
                    options: YouTubeView.views(playlists: services.playlists.offersView(.youtube)),
                    title: \.title,
                    selection: Binding(
                        get: { page },
                        set: {
                            if case .board(let tab) = $0 {
                                stored = tab
                                lists = nil
                            } else {
                                lists = $0
                            }
                        }),
                    spec: page == .playlists || page == .stations
                        ? nil
                        : ListSpec(
                            list: list, choices: (channels ?? []).map(ListChoice.init),
                            shown: (list == .channels ? shownChannels?.count : shownVideos) ?? 0))
                switch page {
                case .board(.channels): ChannelsGrid(channels: shownChannels)
                case .playlists: PlaylistsList(kind: .youtube)
                case .stations: StationsList(kind: .youtube)
                case .board:
                    VideosGrid(
                        sort: app.sort(.videos), reversed: app.reversed(.videos), filters: filters,
                        onDevice: app.downloadedFilter, shown: $shownVideos)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 20, bottom: 20, trailing: 20))
        }
        .barTitle(LibraryTab.youtube.title)
        .environment(reloader)
        .pulling {
            async let reading: Void = loadChannels()
            switch page {
            case .board(.channels): break
            case .playlists: await services.playlists.load()
            default: await reloader.action?()
            }
            await reading
        }
        .selecting(selection, page == .board(.channels) ? .channel : page == .board(.videos) ? .video : nil)
        .task(id: "\(browser.revision)/\(app.sort(.channels).rawValue)/\(app.reversed(.channels))") {
            await loadChannels()
        }
        // Each channel's unwatched mark follows watch state.
        .rereadingOnWatch(page == .board(.channels)) { await loadChannels() }
    }

    /// Channels the server could not answer stay as shown.
    private func loadChannels() async {
        let (sort, reversed) = (YouTubeChannelSort(app.sort(.channels)), app.reversed(.channels))
        channels = (try? await services.youtube.channels(sort: sort, reversed: reversed)) ?? channels
    }
}

struct VideosGrid: View {
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    let sort: LibrarySort
    var reversed = false
    var filters = ListFilters()
    var onDevice: Set<UID>?
    var query: String?
    /// How many videos match, once the first page says.
    var shown: Binding<Int?>?
    @State private var board: YouTubeBoard?

    private var list: Pager<YouTubeVideo>? { board?.videos }
    private var follows: Bool { LibraryList.videos.followsWatch(sort: sort, filters: filters.on) }

    private var key: String {
        "\(sort.rawValue)/\(reversed)/\(filters.hashValue)/\(query ?? "")/\(onDevice?.count ?? -1)"
    }

    var body: some View {
        VStack(spacing: 16) {
            if let list {
                if list.items.isEmpty && list.done {
                    EmptyNote(text: onDevice != nil ? "Nothing downloaded here yet." : "No videos match.")
                }
                ColumnGrid(.videos) {
                    ForEach(list.items, id: \.id) { video in
                        VideoTile(video: video)
                            .selectable(video.id)
                            .onAppear { if video.id == list.items.last?.id { Task { await list.loadMore() } } }
                    }
                }
                if let error = list.error { ErrorNote(text: error) { Task { await list.loadMore() } } }
            } else {
                ProgressView().padding(40)
            }
        }
        .task(id: key) {
            // Typing in a search waits for a pause.
            if query != nil { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let board = board ?? YouTubeBoard(youTube: services.youtube)
            self.board = board
            await board.load(
                .videos, sort: sort, reversed: reversed, filters: filters, onDevice: onDevice, query: query)
        }
        // A change made here refreshes the rows in place; the scroll position stays.
        .task(id: browser.revision) { await list?.refresh() }
        // A watch change refreshes them too: paced while their order or membership follows watch state.
        .rereadingOnWatch(follows, naming: follows ? [] : Set((list?.items ?? []).map(\.id))) { await list?.refresh() }
        .reloads { await list?.refresh(reporting: true) }
        .selectingAll(.init({ list }, id: \.id), token: key)
        .onChange(of: list?.total) { shown?.wrappedValue = list?.total }
    }
}

struct VideoTile: View {
    enum Caption { case channel, age }

    @Environment(Browser.self) private var browser
    let video: YouTubeVideo
    var caption = Caption.channel
    /// The pages its long-press menu is on, whose Go to it leaves out.
    var here: Set<MenuGoTo> = []

    var body: some View {
        Button {
            browser.open(.video(video.id))
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                ArtSquare(id: video.id, aspect: 16 / 9, placeholder: .video)
                    .overlay(alignment: .topTrailing) {
                        WatchDot(status: video.watchStatus)
                    }
                    .overlay(alignment: .bottom) {
                        if let progress = video.progress { ProgressBar(value: progress, height: 4) }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(video.title).font(.system(size: 13, weight: .semibold)).lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    Text(line).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(video.id)
        .videoMenu(video, here: here, selectable: true)
    }

    private var line: String {
        Format.video(video, inChannel: caption == .age)
    }
}

extension View {
    /// A video tile's or row's long-press menu, its For checking the channel's mark.
    func videoMenu(_ video: YouTubeVideo, here: Set<MenuGoTo> = [], selectable: Bool = false) -> some View {
        modifier(VideoTileMenu(video: video, here: here, selectable: selectable))
    }
}

private struct VideoTileMenu: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    let video: YouTubeVideo
    let here: Set<MenuGoTo>
    let selectable: Bool
    @State private var channelMark: Audience?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if selectable { SelectMenuItem(id: video.id) }
                VideoMenu(video: video, tile: true, here: here, audience: channelMark)
            }
            .task(id: "\(video.channelId)/\(browser.revision)") {
                if app.activeProfile?.kind == .adult {
                    channelMark = await services.youtube.channelMark(video.channelId)
                }
            }
    }
}

struct ChannelsGrid: View {
    @Environment(Browser.self) private var browser
    let channels: [YouTubeChannel]?

    var body: some View {
        if let channels {
            if channels.isEmpty { EmptyNote(text: "No channels yet.") }
            ColumnGrid(.posters, spacing: 16) {
                ForEach(channels, id: \.id) { channel in
                    Button {
                        browser.open(.channel(channel.id))
                    } label: {
                        VStack(spacing: 6) {
                            ArtSquare(id: channel.id, round: true, placeholder: .channel)
                                .overlay(alignment: .topTrailing) { WatchDot(status: channel.watchStatus) }
                            Text(channel.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .dimmedOffline(channel.id)
                    .contextMenu {
                        SelectMenuItem(id: channel.id)
                        ChannelMenu(channel: channel, tile: true)
                    }
                    .selectable(channel.id)
                }
            }
            .selectingAll(.init { channels.map(\.id) }, token: channels.map(\.id))
        } else {
            ProgressView().padding(40)
        }
    }
}

struct NewFromChannels: View {
    let videos: [YouTubeVideo]

    var body: some View {
        if !videos.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("New from your channels").font(.system(size: 20, weight: .bold))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(videos, id: \.id) { VideoTile(video: $0).frame(width: 170) }
                    }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .padding(.horizontal, -20)
            }
        }
    }
}

/// Search over video titles in the replica.
struct YouTubeSearchView: View {
    @State private var search = ""
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            if !query.isEmpty {
                VideosGrid(sort: .newest, query: query)
                    .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
            }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.ground)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search YouTube")
        .searchFocused($typing)
        // Back from one of its results, a search keeps the keyboard down.
        .onAppear { if search.isEmpty { typing = true } }
        .toolbar { BrowseToolbar(search: false) }
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }
}
