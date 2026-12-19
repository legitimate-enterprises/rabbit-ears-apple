import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

let videoColumns = Array(repeating: GridItem(.fixed(410), spacing: 40, alignment: .top), count: 4)

struct YouTubeScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists
    /// A stored Unwatched reads as Videos.
    @AppStorage(SavedTab.youTube) private var stored = YouTubeTab.videos
    @State private var board: YouTubeBoard?
    /// Playlists or Stations in place of the board's tabs.
    @State private var lists: YouTubeView?
    @State private var stations: [Station]?

    private var tab: YouTubeTab { stored.tab }

    private var list: LibraryList { tab == .channels ? .channels : .videos }

    var body: some View {
        let filters = app.filters(list)
        let (sort, reversed) = (app.sort(list), app.reversed(list))
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                ViewTabs(
                    options: YouTubeView.views(playlists: playlists.offersView(.youtube)), label: \.title,
                    selection: view
                ) {
                    ListMenus(
                        caption: caption(filters), list: lists == nil ? list : nil,
                        choices: (board?.channels ?? []).map(ListChoice.init))
                }
                switch lists {
                case .playlists: PlaylistTiles(kind: .youtube)
                case .stations: StationTiles(kind: .youtube, list: $stations)
                default: content(filters)
                }
            }
            .padding(EdgeInsets(top: shellTop + 8, leading: 80, bottom: 60, trailing: 80))
        }
        .scrollClipDisabled()
        .task(id: "\(tab.rawValue)/\(sort.rawValue)/\(reversed)/\(filters.hashValue)") {
            if stored != tab { stored = tab }
            guard let model = app.youTubeModel else { return }
            let board = board ?? YouTubeBoard(youTube: model)
            if self.board == nil {
                self.board = board
                Task {
                    await board.loadChannels(
                        sort: YouTubeChannelSort(app.sort(.channels)), reversed: app.reversed(.channels))
                }
            }
            await board.load(tab, sort: sort, reversed: reversed, filters: filters)
        }
        // Returning from the player refreshes the rows in place; the focused tile stays.
        .task(id: browser.returns) { await board?.refresh(tab, sort: sort, reversed: reversed) }
        // So does a watch change: paced while the rows' order, membership or counts follow watch state.
        .rereadingOnWatch(
            app.followsWatch(list), naming: app.followsWatch(list) ? [] : Set((board?.videos?.items ?? []).map(\.id))
        ) { await board?.refresh(tab, sort: sort, reversed: reversed) }
    }

    private var view: Binding<YouTubeView> {
        Binding(
            get: { lists ?? .board(tab) },
            set: { chosen in
                if case .board(let tab) = chosen {
                    (stored, lists) = (tab, nil)
                } else {
                    lists = chosen
                }
            })
    }

    private func caption(_ filters: ListFilters) -> String {
        switch lists {
        case .playlists: Format.count(playlists.playlists(.youtube).count, "playlist")
        case .stations: StationTiles.count(stations)
        default: board?.caption(tab, filters: filters) ?? ""
        }
    }

    @ViewBuilder
    private func content(_ filters: ListFilters) -> some View {
        switch tab {
        case .videos, .unwatched:
            let videos = board?.videos?.items ?? []
            if board?.videos?.done == true && videos.isEmpty {
                Text(filters.isEmpty ? "No videos yet." : "No videos match.").font(.system(size: 30))
                    .foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(80)
            }
            LazyVGrid(columns: videoColumns, alignment: .leading, spacing: 50) {
                ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                    VideoTile(video: video)
                        .onAppear { if index >= videos.count - 8 { Task { await board?.videos?.loadMore() } } }
                }
            }
            .focusSection()
        case .channels:
            LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
                ForEach(board?.channels.matching(filters) ?? [], id: \.id) { ChannelTile(channel: $0) }
            }
            .focusSection()
        }
    }
}

struct VideoTile: View {
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CollectionsModel.self) private var collections
    let video: YouTubeVideo
    /// A channel's own screen leaves its name out of every tile.
    var showsChannel = true
    /// Next up's playlist, which it plays in at once and whose line replaces the channel's.
    var container: HomeEntry?

    var body: some View {
        Button {
            if let container {
                Task {
                    if let queue = await container.queue(playlists: playlists, collections: collections) {
                        browser.play(queue)
                    } else {
                        browser.play(video)
                    }
                }
            } else {
                browser.open(.video(video.id))
            }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtBlock(id: video.id, aspect: 16 / 9, placeholder: .video)
                    .overlay(alignment: .topTrailing) {
                        WatchDot(status: video.watchStatus)
                    }
                    .overlay { if container != nil { PlayBadge(size: 72) } }
                    .overlay(alignment: .bottom) {
                        if let progress = video.progress { ProgressBar(value: progress).padding(14) }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                    Text(container?.containerLine ?? Format.video(video, inChannel: !showsChannel))
                        .font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .buttonStyle(CardButtonStyle())
        .videoMenu(
            VideoMenu(model: catalog, app: app, browser: browser, video: video), here: showsChannel ? [] : [.channel])
    }
}

struct ChannelTile: View {
    @Environment(Browser.self) private var browser
    let channel: YouTubeChannel

    var body: some View {
        Button {
            browser.open(.channel(channel.id))
        } label: {
            VStack(spacing: 14) {
                ArtBlock(id: channel.id, radius: 130, placeholder: .channel).frame(width: 220)
                    .overlay(alignment: .topTrailing) { WatchDot(status: channel.watchStatus) }
                Text(channel.title).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                Text("\(channel.videoCount) videos")
                    .font(.system(size: 26)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CardButtonStyle())
    }
}

struct ChannelView: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var catalog
    let id: UID
    @State private var detail: ChannelDetail?
    @State private var loaded = false
    @State private var together: WatchTogetherModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                if let detail {
                    header(detail)
                    VideoGrid(title: "Videos", videos: detail.videos, showsChannel: false)
                } else if loaded {
                    Text("Not available").font(.system(size: 34)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(80)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(80)
                }
            }
            .padding(Theme.safeArea)
        }
        .scrollClipDisabled()
        .revealsHeaderOnFocus()
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(id)/\(browser.returns)") { await load() }
        .refreshingOnWatch(of: Set(detail?.videos.map(\.id) ?? [])) { await load() }
        .modifier(ContainerTogether(item: detail?.videos.first.map(Item.init(video:)), together: $together))
    }

    private func load() async {
        detail = try? await app.youTubeModel?.channel(id)
        loaded = true
    }

    private func header(_ detail: ChannelDetail) -> some View {
        let channel = detail.channel
        return HStack(alignment: .top, spacing: 48) {
            ArtBlock(id: channel.id, radius: 120, placeholder: .channel).frame(width: 240)
            VStack(alignment: .leading, spacing: 0) {
                Text(channel.title).font(.system(size: 80, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                MetaLine(
                    parts: [
                        Format.count(channel.videoCount, "video"),
                        "\(channel.unwatchedCount) unwatched",
                        channel.lastVideoOn.map { "Last video \(Format.published($0))" } ?? "",
                    ]
                )
                .padding(.top, 4)
                TogetherActions(together: together) {
                    controls(detail).padding(.top, 28).focusSection()
                }
                if let overview = channel.overview {
                    Text(overview).font(.system(size: 28)).foregroundStyle(Theme.synopsis).lineLimit(3).padding(
                        .top, 28)
                }
            }
        }
        .headerFocusSection()
    }
}

extension ChannelView {
    /// Play plays the newest video; Shuffle every video in the channel.
    private func controls(_ detail: ChannelDetail) -> some View {
        let channel = detail.channel
        let adult = app.activeProfile?.kind == .adult
        return HStack(spacing: 24) {
            if let newest = detail.videos.first {
                Button {
                    browser.play(newest)
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(TVButtonStyle(primary: true))
            }
            ShuffleButton(
                items: detail.videos.map(Item.init(video:)), browser: browser, app: app, profile: catalog.profileId)
            WatchedButton(status: channel.watchStatus) {
                Task {
                    do {
                        try await app.youTubeModel?.setWatched(channel.watchStatus.toggled, channel: channel.id)
                    } catch {
                        app.live.say(error.localizedDescription)
                    }
                    self.detail = try? await app.youTubeModel?.channel(id)
                }
            }
            FavoriteButton(id: channel.id)
            MoreButton(
                menu: MoreMenu(
                    subject: .channel, adult: adult, downloads: false, audience: channel.shownAudience.value1,
                    watchTogether: together?.canOpen == true
                ).sections,
                adding: AddTarget(itemIds: [channel.id], kind: .youtube)
            ) { choice in
                guard let audience = choice.audience else { return }
                Task {
                    do { try await app.youTubeModel?.setAudience(audience, channel: channel.id) } catch {
                        app.live.say(error.localizedDescription)
                    }
                    self.detail = try? await app.youTubeModel?.channel(id)
                }
            } perform: { entry in
                if entry == .watchTogether { Task { await together?.open() } }
            }
        }
    }
}

struct VideoGrid: View {
    let title: String
    let videos: [YouTubeVideo]
    var showsChannel = true

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(title).font(.system(size: 34, weight: .bold))
            LazyVGrid(columns: videoColumns, alignment: .leading, spacing: 50) {
                ForEach(videos, id: \.id) { VideoTile(video: $0, showsChannel: showsChannel) }
            }
        }
        .focusSection()
    }
}

extension Browser {
    /// The player knows a YouTube video as a movie.
    func play(_ video: YouTubeVideo, from positionMs: Int64? = nil, together: WatchTogetherModel? = nil) {
        guard together == nil || !watchesTogether(video.id) else { return }
        playing = PlayRequest(item: Item(video: video), positionMs: positionMs, together: together)
    }
}
