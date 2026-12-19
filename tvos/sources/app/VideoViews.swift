import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct VideoDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let id: UID
    @State private var detail: VideoDetail?
    @State private var loaded = false
    @State private var verdict: Components.Schemas.Verdict?
    @State private var media: MediaSummary?
    @State private var together: WatchTogetherModel?
    @FocusState private var playFocused: Bool
    let capabilities: SystemCapabilities

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                if let detail {
                    header(detail.video)
                    NeighborShelf {
                        if let next = detail.next {
                            NeighborSection(heading: "Next video") { VideoRow(video: next) }
                        }
                        if let previous = detail.previous {
                            NeighborSection(heading: "Previous video") { VideoRow(video: previous) }
                        }
                    }
                    if !detail.moreFromChannel.isEmpty {
                        VideoGrid(
                            title: "More from \(detail.video.channelTitle)", videos: detail.moreFromChannel,
                            showsChannel: false)
                    }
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
        // Opens on Play, not on the rows below it, which the focus engine would otherwise reach first from the left.
        .defaultFocus($playFocused, true)
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(id)/\(browser.returns)") {
            detail = try? await app.youTubeModel?.video(id)
            loaded = true
            media = await catalog.media(of: id)
            if let endpoint = app.endpoint {
                verdict = await catalog.playability(id, facts: capabilities.facts(), server: endpoint)?.verdict
            }
        }
        .refreshingOnWatch(of: detail?.videoIds ?? []) { detail = try? await app.youTubeModel?.video(id) }
        .task(id: id) {
            guard let session = app.watchTogether(itemId: id) else { return }
            session.onStart = { [weak session] ms in
                if let session, let video = detail?.video { browser.play(video, from: ms, together: session) }
            }
            together = session
            await session.run()
        }
    }

    private func header(_ video: YouTubeVideo) -> some View {
        let started = video.positionMs > 0
        let synced = together?.inSync == true
        return HStack(alignment: .top, spacing: 56) {
            ArtBlock(id: video.id, aspect: 16 / 9, radius: 16, placeholder: .video).frame(width: 640)
                .overlay(alignment: .bottom) { if let progress = video.progress { ProgressBar(value: progress) } }
            VStack(alignment: .leading, spacing: 0) {
                DetailHeader(
                    title: video.title, facts: Format.video(video, inChannel: true),
                    format: media?.formatLine ?? [], link: (video.channelTitle, .channel(video.channelId)))
                TogetherActions(together: together) {
                    actions(video, started: started, synced: synced)
                        .padding(.top, 32)
                        .focusSection()
                }
                if let overview = video.overview {
                    Text(overview).font(.system(size: 28)).foregroundStyle(Theme.synopsis).lineLimit(4).padding(
                        .top, 30)
                }
                VStack(alignment: .leading, spacing: 12) {
                    if let media, !media.chapters.isEmpty {
                        KeyValue(key: "Chapters", value: "\(media.chapters.count)")
                    }
                    if let media, !media.subtitles.isEmpty {
                        KeyValue(key: "Subtitles", value: media.subtitleLine)
                    }
                    if let height = video.height {
                        KeyValue(key: "Video") {
                            if let verdict {
                                let label = Text(Format.verdict(verdict)).bold()
                                    .foregroundColor(verdict == .directPlay ? Theme.green : Theme.amber)
                                Text("\(height)p · \(label) on this device")
                            } else {
                                Text("\(height)p")
                            }
                        }
                    }
                }
                .padding(.top, 30)
            }
        }
        .headerFocusSection()
    }

    private func actions(_ video: YouTubeVideo, started: Bool, synced: Bool) -> some View {
        HStack(spacing: 24) {
            Button {
                if synced, let together {
                    Task { await together.playTogether() }
                } else {
                    browser.play(video, together: together)
                }
            } label: {
                Label(together.playLabel(started ? "Resume" : "Play"), systemImage: "play.fill")
            }
            .buttonStyle(TVButtonStyle(primary: true))
            .focused($playFocused)
            WatchedButton(status: video.watchStatus) {
                Task {
                    await catalog.setWatched(!video.watched, for: Item(video: video))
                    detail = try? await app.youTubeModel?.video(id)
                }
            }
            FavoriteButton(id: video.id)
            let menu = VideoMenu(
                model: catalog, app: app, browser: browser, video: video, audience: detail?.channelAudience
            ) {
                Task { detail = try? await app.youTubeModel?.video(id) }
            }
            MoreButton(
                menu: menu.menu(inProgress: started && !synced, together: together?.canOpen == true),
                adding: menu.adding, choose: menu.choose
            ) { menu.perform($0, together: together) }
        }
    }
}

/// A video as an episode's row, opening in place of this page.
struct VideoRow: View {
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    let video: YouTubeVideo

    var body: some View {
        Button {
            browser.replace(with: .video(video.id))
        } label: {
            HStack(alignment: .center, spacing: 28) {
                ArtBlock(id: video.id, aspect: 16 / 9, radius: 12, placeholder: .video).frame(width: 240)
                    .overlay(alignment: .bottom) {
                        if let progress = video.progress { ProgressBar(value: progress, height: 6) }
                    }
                    .overlay(alignment: .topTrailing) { WatchDot(status: video.watchStatus) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title).font(.system(size: 32, weight: .bold)).lineLimit(1)
                    Text(Format.video(video, inChannel: true)).font(.system(size: 26)).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle())
        .videoMenu(VideoMenu(model: catalog, app: app, browser: browser, video: video))
    }
}
