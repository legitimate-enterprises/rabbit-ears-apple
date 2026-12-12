import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct ChannelView: View {
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var catalog
    @Environment(AppModel.self) private var app
    let id: UID
    @State private var detail: ChannelDetail?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            if let detail {
                content(detail)
            } else if let failure {
                ErrorNote(text: failure) { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(60)
            }
        }
        .pulling { await load() }
        .background(Theme.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { BrowseToolbar() }
        // Again when a player closes, since what was watched has changed.
        .task(id: "\(id)/\(browser.playing?.id.uuidString ?? "")") { await load() }
    }

    private var adult: Bool { app.activeProfile?.kind == .adult }

    private func load() async {
        do {
            detail = try await services.youtube.channel(id)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func content(_ detail: ChannelDetail) -> some View {
        let channel = detail.channel
        let status = channel.watchStatus
        return VStack(alignment: .leading, spacing: 22) {
            VStack(spacing: 14) {
                ArtSquare(id: channel.id, round: true, placeholder: .channel).frame(width: 130)
                VStack(spacing: 6) {
                    Text(channel.title).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { meta(channel) }
                        VStack(spacing: 4) { meta(channel) }
                    }
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
                VStack(spacing: 10) {
                    if let newest = detail.videos.first {
                        Button {
                            browser.play(Item(video: newest), in: catalog.catalog)
                        } label: {
                            Label("Play newest", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                    }
                    HStack(spacing: 10) {
                        WatchedButton(status: status) {
                            Task {
                                try? await services.youtube.setWatched(status.toggled, channel: channel.id)
                                await load()
                            }
                        }
                        FavoriteButton(id: channel.id).buttonStyle(SecondaryButtonStyle())
                        Menu {
                            DownloadMenu(.channel(channel))
                            if adult { Section { audience(channel.id, channel.shownAudience.value1) } }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.button).buttonStyle(SecondaryButtonStyle())
                        .accessibilityLabel("More")
                    }
                }
                if let overview = channel.overview, !overview.isEmpty {
                    Text(overview).font(.system(size: 14)).foregroundStyle(Theme.synopsis)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Videos").font(.system(size: 17, weight: .bold))
                ColumnGrid(.videos) {
                    ForEach(detail.videos, id: \.id) { VideoTile(video: $0, caption: .age) }
                }
            }
        }
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 20, trailing: 16))
    }

    /// Everyone or Kids lets kids under rating ceilings see the channel; a kid on a list needs it on their list.
    private func audience(_ channel: UID, _ current: Audience) -> some View {
        AudienceMenu(current) { audience in
            Task {
                try? await services.youtube.setAudience(audience, channel: channel)
                await load()
            }
        }
    }

    @ViewBuilder
    private func meta(_ channel: YouTubeChannel) -> some View {
        Text(channel.videoCount == 1 ? "1 video" : "\(channel.videoCount) videos")
        Text("\(channel.unwatchedCount) unwatched")
        if let last = channel.lastVideoOn { Text("Last video \(Format.published(last))") }
    }
}

struct VideoView: View {
    @Environment(Services.self) private var services
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var catalog
    @Environment(AppModel.self) private var app
    @Environment(\.shellLayout) private var layout
    let id: UID
    @State private var detail: VideoDetail?
    @State private var failure: String?
    @State private var media: MediaSummary?
    @State private var verdict: Components.Schemas.Verdict?
    private let capabilities = AppContext.shared.capabilities
    @State private var together: WatchTogetherModel?

    var body: some View {
        ScrollView {
            if let detail {
                content(detail)
            } else if let failure {
                ErrorNote(text: failure) { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(60)
            }
        }
        .background(Theme.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            BrowseToolbar()
        }
        // Again when a player closes, since the position and watched mark have changed.
        .task(id: "\(id)/\(browser.playing?.id.uuidString ?? "")") { await load() }
        .task(id: id) { await watch() }
        .task(id: id) { await probe() }
    }

    private func load() async {
        do {
            detail = try await services.youtube.video(id)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func probe() async {
        media = await catalog.media(of: id)
        if let endpoint = app.endpoint {
            verdict = await catalog.playability(id, facts: capabilities.facts(), server: endpoint)?.verdict
        }
    }

    private func watch() async {
        guard let model = app.watchTogether(itemId: id) else { return }
        let (catalogModel, browser, services) = (catalog, browser, services)
        model.onStart = { [weak model] ms in
            guard let model else { return }
            Task {
                guard let video = try? await services.youtube.video(model.itemId).video else { return }
                browser.play(Item(video: video), in: catalogModel.catalog, from: ms, together: model)
            }
        }
        together = model
        await model.run()
    }

    private func content(_ detail: VideoDetail) -> some View {
        let video = detail.video
        return VStack(alignment: .leading, spacing: 22) {
            header(video)
            details(video)
            if !detail.moreFromChannel.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("More from \(video.channelTitle)").font(.system(size: 17, weight: .bold))
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(detail.moreFromChannel, id: \.id) {
                                VideoTile(video: $0, caption: .age).frame(width: 170)
                            }
                        }
                    }
                }
            }
            if let next = detail.next { NeighborSection(heading: "Next video") { VideoRow(video: next) } }
            if let previous = detail.previous {
                NeighborSection(heading: "Previous video") { VideoRow(video: previous) }
            }
        }
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 20, trailing: 16))
    }

    private func header(_ video: YouTubeVideo) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ArtSquare(id: video.id, aspect: 16 / 9, radius: 10, placeholder: .video)
                .overlay(alignment: .bottom) {
                    if let progress = video.progress { ProgressBar(value: progress, height: 4) }
                }
            VStack(alignment: .leading, spacing: 6) {
                Text(video.title).font(.system(size: 24, weight: .bold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 4) {
                    let facts = Format.video(video, inChannel: true)
                    if !facts.isEmpty { Text(facts + " ·") }
                    Button(video.channelTitle) { browser.open(.channel(video.channelId)) }.buttonStyle(.plain)
                }
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                if let parts = media?.formatLine, !parts.isEmpty {
                    FormatLineView(parts).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }
            actions(video, channelAudience: detail?.channelAudience ?? .adults)
            if let together { TogetherNotice(model: together) }
            if let overview = video.overview, !overview.isEmpty {
                Text(overview).font(.system(size: 14)).foregroundStyle(Theme.synopsis)
            }
        }
    }

    private func resuming(_ video: YouTubeVideo) -> Bool { video.positionMs > 0 }

    private func actions(_ video: YouTubeVideo, channelAudience: Audience) -> some View {
        let stand = Item(video: video)
        let shared = together?.inSync == true ? together : nil
        // The lobby card has Play Together.
        let play =
            Button {
                if let shared {
                    Task { await shared.playTogether() }
                } else {
                    browser.play(stand, in: catalog.catalog)
                }
            } label: {
                Label(
                    shared != nil ? "Play together" : resuming(video) ? "Resume" : "Play", systemImage: "play.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(fullWidth: true))
            .needsServer(.play, video.id)
        let playing = together?.inLobby != true
        return VStack(spacing: 10) {
            if playing { play }
            HStack(spacing: 10) {
                WatchedButton(status: video.watchStatus) {
                    Task {
                        await catalog.setWatched(!video.watched, for: stand)
                        await load()
                    }
                }
                FavoriteButton(id: video.id).buttonStyle(SecondaryButtonStyle())
                more(video, stand: stand, shared: shared != nil, channelAudience: channelAudience)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Start over, Watch together, Dismiss, the channel and Download, then for an adult whom its channel is for.
    private func more(_ video: YouTubeVideo, stand: Item, shared: Bool, channelAudience: Audience) -> some View {
        Menu {
            if video.positionMs > 0, !shared {
                Button("Start over", systemImage: "arrow.counterclockwise") {
                    browser.play(stand, in: catalog.catalog, from: 0)
                }
                .needsServer(.play, video.id)
            }
            if let together, together.current == nil, together.invite == nil {
                Button("Watch together", systemImage: "person.2") { Task { await together.open() } }
            }
            if video.positionMs > 0 {
                Button("Dismiss", systemImage: "xmark") {
                    Task {
                        await catalog.dismiss(stand)
                        await load()
                    }
                }
            }
            Button("Go to channel", systemImage: "play.rectangle") { browser.open(.channel(video.channelId)) }
            DownloadMenu(.video(video))
            if app.activeProfile?.kind == .adult {
                Section {
                    AudienceMenu(channelAudience) { audience in
                        Task {
                            try? await services.youtube.setAudience(audience, channel: video.channelId)
                            await load()
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button).buttonStyle(SecondaryButtonStyle())
        .accessibilityLabel("More")
    }

    @ViewBuilder
    private func details(_ video: YouTubeVideo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Details").font(.system(size: 17, weight: .bold))
            if let media {
                if !media.chapters.isEmpty { KeyValue(key: "Chapters", value: "\(media.chapters.count)") }
                if !media.subtitles.isEmpty { KeyValue(key: "Subtitles", value: media.subtitleLine) }
                if let line = media.videoLine {
                    KeyValue(key: "Video") {
                        if let verdict {
                            let label = Text(Format.verdict(verdict))
                                .foregroundStyle(verdict == .directPlay ? Theme.green : Theme.amber)
                            Text("\(line) · \(label)")
                        } else {
                            Text(line)
                        }
                    }
                }
            }
            KeyValue(key: "Added", value: video.addedAt.formatted(date: .abbreviated, time: .shortened))
        }
    }
}

/// A video as an episode's row, opening in place of this page.
struct VideoRow: View {
    @Environment(Browser.self) private var browser
    @Environment(\.shellLayout) private var layout
    let video: YouTubeVideo

    var body: some View {
        Button {
            browser.replace(with: .video(video.id))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ArtSquare(id: video.id, aspect: 16 / 9, radius: 6, placeholder: .video)
                    .frame(width: layout.wide ? 220 : 120)
                    .overlay(alignment: .bottom) { if let progress = video.progress { ProgressBar(value: progress) } }
                    .overlay(alignment: .topTrailing) { WatchDot(status: video.watchStatus) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title).font(.system(size: layout.wide ? 16 : 14, weight: .semibold))
                        .foregroundStyle(Theme.primary).lineLimit(2).multilineTextAlignment(.leading)
                    Text(Format.video(video, inChannel: true)).font(.system(size: 12))
                        .foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dimmedOffline(video.id)
        .contextMenu { VideoContextMenu(video: video) }
    }
}
