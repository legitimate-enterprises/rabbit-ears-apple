import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct DetailView: View {
    @Environment(CatalogModel.self) private var model
    let id: Item.ID

    var body: some View {
        Group {
            if let item = model.catalog.item(id) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        switch item.kind {
                        case .movie, .episode: PlayableDetail(item: item)
                        case .show, .season: GroupDetail(item: item)
                        }
                    }
                    .padding(EdgeInsets(top: 4, leading: 16, bottom: 20, trailing: 16))
                }
                .pulling { await model.load() }
            } else {
                ContentUnavailableView("Not available", systemImage: "questionmark.square.dashed")
            }
        }
        .background(Theme.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { BrowseToolbar() }
    }
}

/// A movie or an episode: the things that play.
struct PlayableDetail: View {
    @Environment(Services.self) private var services
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    let item: Item
    @State private var cuts = EditionChoice()
    @State private var verdict: Components.Schemas.Verdict?
    @State private var credits: Credits?
    @State private var related: ItemRelated?
    // The player's source of facts, so details and play send the same network group.
    private let capabilities = AppContext.shared.capabilities
    @State private var together: WatchTogetherModel?
    @State private var addTarget: PlaylistTarget?
    @State private var collections: [MovieCollection] = []
    @Environment(\.shellLayout) private var layout

    var body: some View {
        let catalog = model.catalog
        let episode = item.kind == .episode
        let heading = catalog.heading(item)
        let left = cuts.resumes(catalog.watch[item.id]) ? catalog.remainingMs(item.id).map(Format.remaining) : nil
        let progress = cuts.resumes(catalog.watch[item.id]) ? catalog.progress(item.id) : nil
        // Not a Group: a Group hands its modifiers, toolbar and tasks included, to every child.
        DetailColumns {
            if episode {
                episodeHeader(heading, left, progress, catalog)
            } else {
                DetailHeader(
                    item: item, heading: heading, format: media?.formatLine ?? [], left: left, posterWidth: 120,
                    progress: progress, actions: { actions(catalog) }, below: { togetherNotice })
            }
            if !episode, let related { RelatedStrips(related: related) }
            if !episode { OccasionStrips(itemId: item.id) }
            if let credits, !episode, !credits.cast.isEmpty { CastRow(credits: credits) }
            if let credits { CrewRow(credits: credits) }
            details(episode: episode)
            if episode { UpNext(after: item) }
        }
        .navigationTitle(episode ? "" : Catalog.title(item))
        .addToPlaylist($addTarget)
        .onAppear(perform: loadCollections)
        .task(id: item.id) {
            guard let watch = app.watchTogether(itemId: item.id) else { return }
            let (catalogModel, browser, item, cuts) = (model, browser, item, cuts)
            watch.onStart = { [weak watch] ms in
                if let watch {
                    browser.play(
                        item, in: catalogModel.catalog, audioTrackId: cuts.sentAudio(together: true), from: ms,
                        together: watch)
                }
            }
            together = watch
            await watch.run()
        }
        .task(id: item.id) {
            await cuts.load(item.id, from: model)
            credits = await model.credits(item.id)
        }
        .task(id: item.id) { related = await model.related(item.id) }
        // Another title in this same page shows nothing of the last one's while its own loads.
        .onChange(of: item.id) { related = nil }
        .task(id: "\(item.id) \(capabilities.path)") {
            if let endpoint = app.endpoint {
                verdict = await model.playability(item.id, facts: capabilities.facts(), server: endpoint)?.verdict
            }
        }
    }

    /// On a wide iPad, two parts for `DetailColumns`: the still and actions, then the rest.
    @ViewBuilder
    private func episodeHeader(
        _ heading: DetailHeading, _ left: String?, _ progress: Double?, _ catalog: Catalog
    ) -> some View {
        if layout.wide {
            VStack(alignment: .leading, spacing: 12) {
                episodeStill(progress)
                VStack(spacing: 10) { actions(catalog) }
            }
            VStack(alignment: .leading, spacing: 14) {
                episodeTitles(heading, left)
                togetherNotice
                if let overview = item.metadata?.overview {
                    Text(overview).font(.system(size: 15)).foregroundStyle(Theme.synopsis)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                episodeStill(progress)
                episodeTitles(heading, left)
                VStack(spacing: 10) { actions(catalog) }
                togetherNotice
                if let overview = item.metadata?.overview {
                    Text(overview).font(.system(size: 14)).foregroundStyle(Theme.synopsis)
                }
            }
        }
    }

    private func episodeStill(_ progress: Double?) -> some View {
        ArtBlock(item: item, aspect: 16 / 9, radius: 10)
            .overlay(alignment: .bottom) { if let progress { ProgressBar(value: progress, height: 4) } }
    }

    private func episodeTitles(_ heading: DetailHeading, _ left: String?) -> some View {
        HeadingBlock(heading: heading, format: media?.formatLine ?? [], left: left, size: 24)
    }

    private var media: MediaSummary? { cuts.file.map(MediaSummary.init) }

    /// The edition choice too, which Watch together hides since it plays the default.
    @ViewBuilder
    private var togetherNotice: some View {
        if together?.current == nil { EditionPicker(cuts: cuts) }
        if let together { TogetherNotice(model: together) }
    }

    @ViewBuilder
    private func actions(_ catalog: Catalog) -> some View {
        let inProgress = cuts.resumes(catalog.watch[item.id])
        let shared = together?.inSync == true ? together : nil
        let sent = cuts.sent(together: together?.current != nil)
        let audio = cuts.sentAudio(together: together?.current != nil)
        // The lobby card has Play Together.
        let play =
            Button {
                // Plays for every member; each player opens as the shared state turns to playing.
                if let shared {
                    Task { await shared.playTogether() }
                } else {
                    browser.play(item, in: catalog, audioTrackId: audio, edition: sent)
                }
            } label: {
                Label(shared != nil ? "Play together" : inProgress ? "Resume" : "Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(fullWidth: true)).needsServer(.play, item.id)
        let playing = together?.inLobby != true
        // Play has its own line on a phone, and shares the icons' on a wide iPad.
        if playing, !layout.wide { play }
        HStack(spacing: 10) {
            if playing, layout.wide { play }
            ItemMoreMenu(
                item: item, together: together, editionId: cuts.sent(together: false) ?? nil,
                startOver: inProgress && shared == nil
                    ? { browser.play(item, in: catalog, audioTrackId: audio, edition: sent, from: 0) } : nil,
                cuts: cuts, target: $addTarget)
        }
        .frame(maxWidth: .infinity)
        NeighborButtons(related: related)
    }

    @ViewBuilder
    private func details(episode: Bool) -> some View {
        if media != nil || !collections.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Details").font(.system(size: 17, weight: .bold))
                if !collections.isEmpty { CollectionLinks(collections: collections) }
                if let media { mediaLines(media, episode: episode) }
            }
        }
    }

    /// Only a movie's own details name its collections.
    private func loadCollections() {
        guard item.kind == .movie else { return }
        Task { collections = await services.collections.collections(of: item.id) }
    }

    @ViewBuilder
    private func mediaLines(_ media: MediaSummary, episode: Bool) -> some View {
        if let audio = cuts.audio { KeyValue(key: "Audio", value: media.label(audio)) }
        if !media.subtitles.isEmpty { KeyValue(key: "Subtitles", value: media.subtitleLine) }
        if let video = media.videoLine {
            KeyValue(key: "Video") {
                if let verdict {
                    let label = Text(Format.verdict(verdict))
                        .foregroundStyle(verdict == .directPlay ? Theme.green : Theme.amber)
                    Text("\(video) · \(label) on this device")
                } else {
                    Text(video)
                }
            }
        }
        if !episode {
            KeyValue(key: "File") { Text(media.fileLine).foregroundStyle(Theme.secondary) }
        }
    }
}

/// A show or a season: its children and a Resume for the right episode.
struct GroupDetail: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    let item: Item
    @State private var credits: Credits?
    @State private var addTarget: PlaylistTarget?
    @Environment(\.shellLayout) private var layout

    var body: some View {
        let catalog = model.catalog
        let play = catalog.playAction(for: item.id)
        let target = play?.target
        let show = item.kind == .show
        let children = catalog.children(of: item.id)
        let left = target.flatMap { target in
            catalog.remainingMs(target.id).map { "\(Format.remaining(ms: $0)) in \(Format.episodeCode(target))" }
        }
        DetailColumns {
            DetailHeader(
                item: item, heading: catalog.heading(item), left: show ? left : nil, posterWidth: show ? 120 : 100,
                progress: catalog.resumeProgress(item.id), titledUnderArt: !show
            ) {
                let episodes = catalog.episodes(under: item.id)
                let season =
                    show
                    ? children.first(where: { $0.id == target?.parentId })
                        ?? children.first(where: { $0.kind == .season })
                    : nil
                let playButton = play.map { play in
                    Button {
                        browser.play(play.target, in: catalog)
                    } label: {
                        Label(play.label, systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: true)).needsServer(.play, play.target.id)
                }
                // Play has its own line on a phone, and shares the icons' on a wide iPad.
                if !layout.wide { playButton }
                HStack(spacing: 10) {
                    if layout.wide { playButton }
                    ItemMoreMenu(
                        item: item, episodes: season.map { season in { browser.open(season) } },
                        shuffle: play != nil && episodes.contains(where: VideoQueue.shuffles)
                            ? { browser.shuffle(episodes, downloads: app.downloads, profile: model.profileId) } : nil,
                        target: $addTarget)
                }
                .frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: show ? 12 : 0) {
                HStack(spacing: 8) {
                    Text(show ? "Seasons" : "Episodes").font(.system(size: 17, weight: .bold))
                    if layout.wide, !show {
                        Spacer(minLength: 0)
                        SeasonPicker(season: item)
                    }
                }
                .padding(.bottom, show ? 0 : 4)
                if show {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) { ForEach(children) { SeasonTile(item: $0) } }
                    }
                } else {
                    ForEach(children) { EpisodeRow(item: $0, current: $0.id == target?.id) }
                }
            }
            .task(id: item.id) { if show { credits = await model.credits(item.id) } }
            if let credits {
                if !credits.cast.isEmpty { CastRow(credits: credits) }
                CrewRow(credits: credits)
            }
        }
        .navigationTitle(show ? Catalog.title(item) : "")
        .addToPlaylist($addTarget)
    }
}
