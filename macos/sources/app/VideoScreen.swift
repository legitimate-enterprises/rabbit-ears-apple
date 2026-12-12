import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct VideoScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var catalog
    let id: UID
    @State private var detail: VideoDetail?
    @State private var failed = false
    @State private var media: MediaSummary?
    @State private var verdict: Components.Schemas.Verdict?
    @State private var together: WatchTogetherModel?
    let capabilities: SystemCapabilities

    var body: some View {
        Group {
            if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header(detail.video)
                        details(detail.video)
                        if !detail.moreFromChannel.isEmpty {
                            Heading(text: "More from \(detail.video.channelTitle)")
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 14) {
                                    ForEach(detail.moreFromChannel, id: \.id) {
                                        VideoTile(video: $0, showsChannel: false).frame(width: 180)
                                    }
                                }
                            }
                        }
                        if let next = detail.next {
                            NeighborSection(heading: "Next video") { VideoRow(video: next) }
                        }
                        if let previous = detail.previous {
                            NeighborSection(heading: "Previous video") { VideoRow(video: previous) }
                        }
                    }
                    .padding(EdgeInsets(top: 18, leading: 22, bottom: 24, trailing: 22))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .pageTitle(detail.video.title)
            } else if failed {
                ContentUnavailableView("Not available", systemImage: "questionmark.square.dashed")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(id)/\(browser.revision)") {
            detail = try? await app.youtubeModel?.video(id)
            failed = detail == nil
        }
        .task(id: id) {
            media = await catalog.media(of: id)
            if let endpoint = app.endpoint {
                verdict = await catalog.playability(id, facts: capabilities.facts(), server: endpoint)?.verdict
            }
        }
        .watchTogether(itemId: id, model: $together) { position, model in
            if let video = detail?.video { browser.play(video, from: position, together: model) }
        }
    }

    private func header(_ video: YouTubeVideo) -> some View {
        let inProgress = video.positionMs > 0
        return HStack(alignment: .top, spacing: 24) {
            // The still gives up width before the details column does.
            Art(id: video.id, aspect: 16 / 9, radius: 10, placeholder: .video).frame(minWidth: 240, maxWidth: 360)
                .overlay(alignment: .bottom) {
                    if let progress = video.progress { ProgressBar(value: progress, height: 4) }
                }
            VStack(alignment: .leading, spacing: 14) {
                DetailHeader(
                    title: video.title,
                    facts: Format.video(video, inChannel: true),
                    left: inProgress ? Format.remaining(ms: max(0, (video.durationMs ?? 0) - video.positionMs)) : nil,
                    format: media?.formatLine ?? [], channel: (video.channelTitle, video.channelId))
                if let verdict { PlayabilityLine(verdict: verdict) }
                TogetherLobby(together: together)
                buttons(video, inProgress: inProgress)
                if let overview = video.overview {
                    Text(overview).font(.system(size: 13)).foregroundStyle(Theme.synopsis)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            }
        }
    }

    private func buttons(_ video: YouTubeVideo, inProgress: Bool) -> some View {
        Flow {
            Button {
                if let together, together.inSync {
                    Task { await together.playTogether() }
                } else {
                    browser.play(video, together: together)
                }
            } label: {
                Label(playTitle(video, inProgress), systemImage: "play.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .needsServer(.play, video.id)
            WatchedButton(status: video.watchStatus) {
                Task {
                    await catalog.setWatched(!video.watched, for: Item(video: video))
                    browser.revision += 1
                }
            }
            FavoriteButton(id: video.id)
            Menu {
                if inProgress, together?.inSync != true {
                    Button("Start over") { browser.play(video, from: 0, together: together) }
                        .needsServer(.play, video.id)
                }
                if let together, together.canOpen { Button("Watch together") { Task { await together.open() } } }
                if video.positionMs > 0 {
                    Button("Dismiss") {
                        Task {
                            await catalog.dismiss(Item(video: video))
                            browser.revision += 1
                        }
                    }
                }
                DownloadMenu(.video(video))
                if app.isAdult {
                    Divider()
                    AudienceMenu(detail?.channelAudience ?? .adults) { audience in
                        Task {
                            do { try await app.youtubeModel?.setAudience(audience, channel: video.channelId) } catch {
                                app.live.say(error.localizedDescription)
                            }
                            browser.revision += 1
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SecondaryButtonStyle()).fixedSize()
            .accessibilityLabel("More")
            TogetherControl(together: together)
        }
    }

    private func playTitle(_ video: YouTubeVideo, _ inProgress: Bool) -> String {
        if together?.inSync == true { return "Play together" }
        return inProgress ? "Resume" : "Play"
    }

    private func details(_ video: YouTubeVideo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading(text: "Details")
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                if let media, !media.chapters.isEmpty {
                    KeyValue(key: "Chapters", value: "\(media.chapters.count)")
                }
                if let media, !media.subtitles.isEmpty { KeyValue(key: "Subtitles", value: media.subtitleLine) }
                if let line = media?.videoLine { KeyValue(key: "Video", value: line) }
                KeyValue(key: "Added", value: Self.added(video.addedAt))
                if let source = video.sourceUrl.flatMap(URL.init(string:)) {
                    GridRow {
                        Text("Source").foregroundStyle(Theme.secondary).gridColumnAlignment(.leading)
                        Link("Open on YouTube", destination: source).foregroundStyle(Theme.synopsis)
                    }
                    .font(.system(size: 13))
                }
            }
        }
    }

    /// `Today, 6:12 AM`, or the date for an older one.
    private static func added(_ date: Date) -> String {
        let time = date.formatted(.dateTime.hour().minute())
        if Calendar.current.isDateInToday(date) { return "Today, \(time)" }
        return "\(date.formatted(.dateTime.month(.abbreviated).day().year())), \(time)"
    }
}

/// A video as an episode's row, opening in place of this page.
struct VideoRow: View {
    @Environment(Browser.self) private var browser
    let video: YouTubeVideo

    var body: some View {
        Button {
            browser.replace(with: .video(video.id))
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Art(id: video.id, aspect: 16 / 9, placeholder: .video).frame(width: 160)
                    .overlay(alignment: .bottom) { if let progress = video.progress { ProgressBar(value: progress) } }
                    .overlay(alignment: .topTrailing) { WatchDot(status: video.watchStatus) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                    Text(Format.video(video, inChannel: true)).font(.system(size: 13))
                        .foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(.vertical, 10)
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).dimmedOffline(video.id)
        .contextMenu { VideoContextMenu(video: video) }
    }
}
