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
            NeighborSections(related: related)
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
            episodeStill(progress)
            VStack(alignment: .leading, spacing: 14) {
                episodeTitles(heading, left)
                actions(catalog)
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
                actions(catalog)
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

    /// The edition and audio choices too, which Watch together hides since it plays the default.
    @ViewBuilder
    private var togetherNotice: some View {
        if together?.current == nil {
            EditionPicker(cuts: cuts)
            if cuts.file != nil, !cuts.audioChoices.isEmpty {
                KeyValue(key: "Audio") { AudioPicker(cuts: cuts).labelsHidden().fixedSize() }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        if let together { TogetherNotice(model: together) }
    }

    private func actions(_ catalog: Catalog) -> some View {
        let inProgress = cuts.resumes(catalog.watch[item.id])
        let shared = together?.inSync == true ? together : nil
        let sent = cuts.sent(together: together?.current != nil)
        let audio = cuts.sentAudio(together: together?.current != nil)
        let status = catalog.watchStatus(item.id)
        return ControlRow(leading: true) {
            // The lobby card has Play Together.
            if together?.inLobby != true {
                PlayButton(label: shared != nil ? "Play Together" : inProgress ? "Resume" : "Play", id: item.id) {
                    // Plays for every member; each player opens as the shared state turns to playing.
                    if let shared {
                        Task { await shared.playTogether() }
                    } else {
                        browser.play(item, in: catalog, audioTrackId: audio, edition: sent)
                    }
                }
            }
        } icons: {
            WatchedButton(status: status) { Task { await model.setWatched(status.toggled, for: item) } }
            FavoriteButton(id: item.id).buttonStyle(.icon)
            MoreButton {
                TitleMenu(
                    item: item, together: together, editionId: cuts.sent(together: false) ?? nil,
                    startOver: shared == nil
                        ? { browser.play(item, in: catalog, audioTrackId: audio, edition: sent, from: 0) } : nil,
                    target: $addTarget)
            }
        }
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
    @State private var together: WatchTogetherModel?
    @Environment(\.shellLayout) private var layout

    var body: some View {
        let catalog = model.catalog
        let target = catalog.resumeTarget(for: item.id)
        let show = item.kind == .show
        let children = catalog.children(of: item.id)
        let left = target.flatMap { target in
            catalog.remainingMs(target.id).map { "\(Format.remaining(ms: $0)) in \(Format.episodeCode(target))" }
        }
        DetailColumns {
            DetailHeader(
                item: item, heading: catalog.heading(item), left: show ? left : nil, posterWidth: show ? 120 : 100,
                progress: catalog.resumeProgress(item.id), actions: { controls(catalog, target) },
                below: { if let together { TogetherNotice(model: together) } }, titledUnderArt: !show)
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
                    ForEach(children) { EpisodeRow(item: $0, current: $0.id == target?.id, here: [.season]) }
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
        // Watch together plays the episode Play would.
        .together(on: target?.id, $together) { watch, ms in
            if let target { browser.play(target, in: model.catalog, from: ms, together: watch) }
        }
    }

    private func controls(_ catalog: Catalog, _ target: Item?) -> some View {
        let play = catalog.containerPlay(item.id)
        let shared = together?.inSync == true ? together : nil
        let episodes = catalog.episodes(under: item.id)
        let status = catalog.watchStatus(item.id)
        return ControlRow(span: play?.span, leading: true) {
            if let play, let target, together?.inLobby != true {
                PlayButton(label: shared != nil ? "Play Together" : play.label, id: target.id) {
                    if let shared {
                        Task { await shared.playTogether() }
                    } else {
                        browser.play(target, in: catalog)
                    }
                }
            }
        } icons: {
            if target != nil, episodes.contains(where: VideoQueue.shuffles) {
                ShuffleButton { browser.shuffle(episodes, downloads: app.downloads, profile: model.profileId) }
            }
            WatchedButton(status: status) { Task { await model.setWatched(status.toggled, for: item) } }
            FavoriteButton(id: item.id).buttonStyle(.icon)
            MoreButton { TitleMenu(item: item, together: together, target: $addTarget) }
        }
    }
}
