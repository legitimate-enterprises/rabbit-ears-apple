import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct YouTubeScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    let search: String
    @AppStorage(SavedTab.youTube) private var tab = YouTubeTab.videos
    /// Playlists or Stations in place of the videos and channels.
    @State private var lists: YouTubeView?
    @State private var board: YouTubeBoard?
    @State private var selection = Selection()

    private var shown: YouTubeTab { search.isEmpty ? tab.tab : .videos }
    private var list: LibraryList { shown == .channels ? .channels : .videos }
    private var channels: [YouTubeChannel] { board?.channels ?? [] }
    private var videos: Pager<YouTubeVideo>? { board?.videos }

    var body: some View {
        let filters = app.filters(list)
        let listed = shown == .channels ? channels.matching(filters) : []
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    ViewTabs(options: views, label: \.title, selection: view)
                    Spacer()
                    if lists == nil || !search.isEmpty {
                        SelectButton(selection: selection, kind: shown == .channels ? .channel : .video)
                    }
                }
                switch search.isEmpty ? lists : nil {
                case .playlists: PlaylistGrid(kind: .youtube)
                case .stations: StationGrid(kind: .youtube)
                default:
                    ListBar(list: list, choices: channels.map(ListChoice.init))
                    switch shown {
                    case .videos, .unwatched: videoGrid
                    case .channels: channelGrid(listed)
                    }
                }
            }
            .padding(EdgeInsets(top: 10, leading: 22, bottom: 24, trailing: 22))
        }
        .selectionBar(
            selection, shown == .channels ? .channel : .video,
            order: shown == .channels ? listed.map(\.id) : (videos?.items ?? []).map(\.id),
            source: shown == .channels ? nil : .init({ videos }, id: \.id)
        )
        .onChange(of: shown) { selection.end() }
        .onChange(of: lists) { selection.end() }
        .navigationSubtitle(board?.caption(shown, filters: filters, searching: !search.isEmpty) ?? "")
        .task(id: "\(app.sort(.channels).rawValue)/\(app.reversed(.channels))/\(browser.revision)") {
            await loadChannels()
        }
        .task(
            id: "\(shown.rawValue)/\(app.sort(.videos).rawValue)/\(app.reversed(.videos))/"
                + "\(app.filters(.videos).hashValue)/\(search)"
        ) {
            await load()
        }
        // A change made here refreshes the rows in place; the scroll position stays.
        .task(id: browser.revision) { await refreshVideos() }
        // A watch change refreshes them too: paced while their order or membership follows watch state.
        .rereadingOnWatch(
            app.followsWatch(.videos), naming: app.followsWatch(.videos) ? [] : Set((videos?.items ?? []).map(\.id))
        ) { await refreshVideos() }
        // Each channel's unwatched mark follows watch state.
        .rereadingOnWatch { await loadChannels() }
    }

    private var views: [YouTubeView] { YouTubeView.views(playlists: playlists?.offersView(.youtube) == true) }

    private var view: Binding<YouTubeView> {
        Binding(
            get: { search.isEmpty ? lists ?? .board(tab.tab) : .board(.videos) },
            set: { view in
                if case .board(let picked) = view {
                    lists = nil
                    if picked != tab.tab { tab = picked }
                } else {
                    lists = view
                }
            })
    }

    private var downloadedOnly: Bool { app.downloads?.downloadedOnly == true }

    private var videoGrid: some View {
        let loaded = videos?.items ?? []
        return VStack(alignment: .leading, spacing: 16) {
            if videos?.done == true && loaded.isEmpty {
                Text(downloadedOnly ? "Nothing downloaded here yet." : "No videos match.")
                    .foregroundStyle(Theme.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16, alignment: .top)], spacing: 18) {
                ForEach(loaded, id: \.id) { video in
                    VideoTile(video: video)
                        .selectable(selection, video.id, in: loaded.map(\.id))
                        .onAppear { if video.id == loaded.last?.id { Task { await videos?.loadMore() } } }
                }
            }
        }
    }

    private func channelGrid(_ listed: [YouTubeChannel]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 16, alignment: .top)], spacing: 18) {
            let order = listed.map(\.id)
            ForEach(listed, id: \.id) {
                ChannelTile(channel: $0).selectable(selection, $0.id, in: order)
            }
        }
    }

    private func load() async {
        guard shown != .channels, let board = loaded() else { return }
        if !search.isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        await board.load(
            .videos, sort: app.sort(.videos), reversed: app.reversed(.videos), filters: app.filters(.videos),
            onDevice: app.downloadedFilter, query: search.isEmpty ? nil : search)
    }

    private func loadChannels() async {
        await loaded()?.loadChannels(sort: YouTubeChannelSort(app.sort(.channels)), reversed: app.reversed(.channels))
    }

    private func refreshVideos() async {
        await board?.refresh(.videos, sort: app.sort(.videos), reversed: app.reversed(.videos))
    }

    /// The board, made on first use once a profile is active.
    private func loaded() -> YouTubeBoard? {
        if board == nil, let model = app.youtubeModel { board = YouTubeBoard(youTube: model) }
        return board
    }
}

struct VideoTile: View {
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    @Environment(CollectionsModel.self) private var collections: CollectionsModel?
    let video: YouTubeVideo
    var showsChannel = true
    var here: Set<MenuGoTo> = []
    /// Next up's entry: a click plays the video in its playlist, under that playlist's line.
    var home: HomeEntry?

    var body: some View {
        Button {
            if home == nil { browser.open(.video(video.id)) } else { play() }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                let progress = video.progress
                Art(
                    id: video.id, aspect: 16 / 9, placeholder: .video,
                    badges: StatusBadges(id: video.id, overBar: progress != nil)
                )
                .overlay(alignment: .topTrailing) { WatchDot(status: video.watchStatus) }
                .overlay(alignment: .bottom) {
                    if let progress { ProgressBar(value: progress).padding(6) }
                }
                Text(video.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                Text(caption).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(video.id)
        .contextMenu { VideoContextMenu(video: video, here: here, play: play) }
    }

    private var caption: String {
        home?.containerLine ?? Format.video(video, inChannel: !showsChannel)
    }

    private func play() {
        browser.play(home, playlists: playlists, collections: collections) { browser.play(video) }
    }
}

struct VideoStrip: View {
    let title: String
    let videos: [YouTubeVideo]

    var body: some View {
        if !videos.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Heading(text: title)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(videos, id: \.id) { VideoTile(video: $0).frame(width: 224) }
                    }
                }
            }
        }
    }
}

struct InProgressVideoRow: View {
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    @Environment(CollectionsModel.self) private var collections: CollectionsModel?
    let video: YouTubeVideo
    var home: HomeEntry?

    var body: some View {
        Button(action: play) {
            HStack(spacing: 10) {
                Art(id: video.id, aspect: 16 / 9, radius: 4, placeholder: .video).frame(width: 88)
                    .overlay(alignment: .topTrailing) { WatchDot(status: video.watchStatus) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.channelTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text("\(video.title) · \(left)").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                    if let progress = video.progress { ProgressBar(value: progress).padding(.top, 4) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { VideoContextMenu(video: video, play: play) }
    }

    private func play() {
        browser.play(home, playlists: playlists, collections: collections) { browser.play(video) }
    }

    private var left: String { video.timeLeft }
}

struct ChannelTile: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let channel: YouTubeChannel

    var body: some View {
        Button {
            browser.open(.channel(channel.id))
        } label: {
            VStack(spacing: 6) {
                Art(id: channel.id, circle: true, placeholder: .channel).frame(width: 110)
                    .overlay(alignment: .topTrailing) { WatchDot(status: channel.watchStatus) }
                Text(channel.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                Text("\(channel.videoCount) videos")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(channel.id)
        .contextMenu {
            SelectMenuItem()
            ChannelMenu(channel: channel, tile: true) {
                Task {
                    if let newest = try? await app.youtubeModel?.videos(channelId: channel.id, limit: 1).items.first {
                        browser.play(newest)
                    }
                }
            }
        }
    }
}
