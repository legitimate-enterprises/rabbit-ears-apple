import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct ChannelScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let id: UID
    @State private var sort = YouTubeVideoSort.newest
    @State private var detail: ChannelDetail?
    @State private var failed = false
    @State private var together: WatchTogetherModel?

    var body: some View {
        Group {
            if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header(detail)
                        HStack {
                            Heading(text: "Videos")
                            Spacer()
                            Picker("Sort", selection: $sort) {
                                ForEach(YouTubeVideoSort.allCases, id: \.self) { Text($0.title) }
                            }
                            .fixedSize()
                        }
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 220), spacing: 16, alignment: .top)], spacing: 18
                        ) {
                            ForEach(detail.videos, id: \.id) {
                                VideoTile(video: $0, showsChannel: false, here: [.channel])
                            }
                        }
                    }
                    .padding(EdgeInsets(top: 18, leading: 22, bottom: 24, trailing: 22))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .pageTitle(detail.channel.title)
            } else if failed {
                ContentUnavailableView("Not available", systemImage: "questionmark.square.dashed")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(id)/\(sort.rawValue)/\(browser.revision)") { await load() }
        // Sorted by plays, the order follows watch state.
        .rereadingOnWatch(sort == .played, naming: sort == .played ? [] : Set(detail?.videos.map(\.id) ?? [])) {
            await load()
        }
        // Watch together plays the newest video, as Play does.
        .watchTogether(itemId: detail.flatMap(newestVideo)?.id, model: $together) { position, session in
            if let newest = detail.flatMap(newestVideo) { browser.play(newest, from: position, together: session) }
        }
    }

    private func load() async {
        detail = try? await app.youtubeModel?.channel(id, sort: sort)
        failed = detail == nil
    }

    private func newestVideo(_ detail: ChannelDetail) -> YouTubeVideo? {
        detail.videos.max { ($0.publishedOn ?? "") < ($1.publishedOn ?? "") }
    }

    private func header(_ detail: ChannelDetail) -> some View {
        let channel = detail.channel
        let newest = newestVideo(detail)
        return HStack(alignment: .top, spacing: 24) {
            Art(id: channel.id, circle: true, placeholder: .channel).frame(width: 130)
            VStack(alignment: .leading, spacing: 14) {
                Text(channel.title).font(.system(size: 26, weight: .bold))
                HStack(spacing: 10) {
                    Text("\(channel.videoCount) videos")
                    if channel.unwatchedCount > 0 { Text("\(channel.unwatchedCount) unwatched") }
                    if let last = channel.lastVideoOn { Text("Last video \(Format.published(last))") }
                }
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                TogetherLobby(together: together)
                Flow {
                    ContainerPlayButtons(
                        label: "Play", playId: newest?.id, play: { if let newest { browser.play(newest) } },
                        shuffle: detail.videos.isEmpty ? nil : { shuffle(detail.videos) }, together: together)
                    WatchedButton(status: channel.watchStatus) {
                        Task {
                            do {
                                try await app.youtubeModel?.setWatched(
                                    channel.watchStatus.toggled, channel: channel.id)
                            } catch {
                                app.live.say(error.localizedDescription)
                            }
                            browser.revision += 1
                        }
                    }
                    FavoriteButton(id: channel.id)
                    MoreButton {
                        ChannelMenu(channel: channel, together: together) { if let newest { browser.play(newest) } }
                    }
                    TogetherControl(together: together)
                }
                if let overview = channel.overview {
                    Text(overview).font(.system(size: 13)).foregroundStyle(Theme.synopsis)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            }
        }
    }

    private func shuffle(_ videos: [YouTubeVideo]) {
        guard let profile = app.activeProfile?.id else { return }
        browser.shuffle(videos.map(Item.init(video:)), downloads: app.downloads, profile: profile)
    }
}
