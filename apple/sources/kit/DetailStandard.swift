import Foundation
import RabbitEarsAPI
import SwiftUI

/// What a movie, show, season or episode detail page says above its buttons; every client reads it from here.
public struct DetailHeading: Equatable, Sendable {
    /// The eyebrow above the title: each part names an item the page links to.
    public struct Link: Equatable, Sendable {
        public let text: String
        public let itemId: Item.ID
    }

    public var eyebrow: [Link]
    public var title: String
    public var rating: String?
    /// The first sub-line, parts joined by the separator.
    public var facts: String
}

extension Catalog {
    /// A season or episode takes its show's rating.
    public func heading(_ item: Item) -> DetailHeading {
        let show = show(of: item)
        let rating = (item.kind == .movie ? item : show)?.metadata?.contentRating.flatMap { $0.isEmpty ? nil : $0 }
        let genres = item.genres?.map(\.name).joined(separator: ", ")
        let runtime = Format.duration(minutes: item.metadata?.runtimeMinutes)
        switch item.kind {
        case .movie, .show:
            let year = Self.year(item).map { " (\($0))" } ?? ""
            let seasons = item.kind == .show ? seasonCount(item) : 0
            return DetailHeading(
                eyebrow: [], title: Self.title(item) + year, rating: rating,
                facts: Format.joined([
                    runtime, seasons > 0 ? Format.count(seasons, "season") : nil, genres,
                ]))
        case .season:
            let year = Format.seasonYear(item, self).map { " (\($0))" } ?? ""
            let episodes = children(of: item.id).count
            return DetailHeading(
                eyebrow: show.map { [.init(text: Self.title($0), itemId: $0.id)] } ?? [],
                title: Self.seasonTitle(item) + year, rating: rating,
                facts: Format.joined([
                    Format.seasonRuntime(item, self), episodes > 0 ? Format.count(episodes, "episode") : nil,
                ]))
        case .episode:
            let season = parent(of: item)
            let eyebrow =
                (show.map { [DetailHeading.Link(text: Self.title($0), itemId: $0.id)] } ?? [])
                + (season.map { [.init(text: Self.seasonTitle($0), itemId: $0.id)] } ?? [])
            return DetailHeading(
                eyebrow: eyebrow,
                title: [item.episodeNumber.map { "\($0)." }, Self.title(item)].compactMap { $0 }
                    .joined(separator: " "),
                rating: rating, facts: Format.joined([runtime, Format.airDate(item.metadata?.releaseDate)]))
        case .unknown:
            return DetailHeading(eyebrow: [], title: Self.title(item), rating: nil, facts: "")
        }
    }

    /// `Season 2`; a season without a number (Specials) keeps its own name.
    static func seasonTitle(_ season: Item) -> String {
        guard let number = season.seasonNumber, number > 0 else { return title(season) }
        return "Season \(number)"
    }

    /// What Play on a show or season does: the episode, and whether it resumes one in progress.
    public struct PlayAction: Equatable, Sendable {
        public let target: Item
        public let resumes: Bool
        /// `Resume S1E2` or `Play S1E2`.
        public let label: String
    }

    /// The episode in scope that Play starts, by `resumeTarget`'s rule: one in progress, else the next
    /// unwatched after the last watched, else the first, which also starts over when all are watched.
    public func playAction(for id: Item.ID) -> PlayAction? {
        guard let target = resumeTarget(for: id) else { return nil }
        let resumes = isInProgress(target.id)
        let code = "S\(target.seasonNumber ?? 0)E\(target.episodeNumber ?? 0)"
        return PlayAction(target: target, resumes: resumes, label: (resumes ? "Resume " : "Play ") + code)
    }
}

/// One part of a movie, episode or video's format line: a generic SF Symbol and its words.
public struct FormatPart: Equatable, Sendable {
    public let symbol: String
    public let text: String
}

extension MediaSummary {
    /// The file Play will use: resolution, HDR, default audio, subtitle languages; a missing part is left out.
    public var formatLine: [FormatPart] {
        var parts: [FormatPart] = []
        if let video, let height = video.height, height > 0 {
            parts.append(FormatPart(symbol: "display", text: Format.quality(width: video.width ?? 0, height: height)))
        }
        if let hdr = video?.hdrFormat {
            parts.append(FormatPart(symbol: "sun.max", text: Self.hdrNames[hdr, default: "HDR"]))
        }
        if let audio = defaultAudio {
            let atmos = audio.profile?.localizedCaseInsensitiveContains("atmos") == true ? " · Atmos" : ""
            parts.append(FormatPart(symbol: "speaker.wave.2", text: label(audio) + atmos))
        }
        let languages = Self.distinct(subtitles.map { Format.language($0.language) })
        if !languages.isEmpty {
            parts.append(FormatPart(symbol: "captions.bubble", text: languages.joined(separator: ", ")))
        }
        return parts
    }
}

/// A crew member once, with every job they held.
public struct CrewMember: Equatable, Sendable {
    public let personId: Person.ID
    public let name: String
    public let job: String?
    public let headshotUrl: String?
}

extension Credits {
    /// In the order the server returns the crew; a person with several jobs stands at their first credit.
    public var crewPeople: [CrewMember] {
        var order: [Person.ID] = []
        var people: [Person.ID: (credit: Components.Schemas.Credit, jobs: [String])] = [:]
        for credit in crew {
            if people[credit.personId] == nil {
                order.append(credit.personId)
                people[credit.personId] = (credit, [])
            }
            if let job = credit.job, !job.isEmpty, people[credit.personId]?.jobs.contains(job) == false {
                people[credit.personId]?.jobs.append(job)
            }
        }
        return order.compactMap { id in
            people[id].map {
                CrewMember(
                    personId: id, name: $0.credit.name, job: $0.jobs.isEmpty ? nil : $0.jobs.joined(separator: ", "),
                    headshotUrl: $0.credit.headshotUrl)
            }
        }
    }
}

/// The small outlined rating that follows a title; it takes the font and color of its surroundings.
public struct RatingBadge: View {
    let text: String

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text).font(.footnote.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 1))
            .accessibilityLabel("Rated \(text)")
    }
}

/// Icon and text for each part, with no badges; it takes the font and color of its surroundings.
public struct FormatLineView: View {
    let parts: [FormatPart]

    public init(_ parts: [FormatPart]) { self.parts = parts }

    public var body: some View {
        Flow(spacing: 14) {
            ForEach(parts, id: \.symbol) { part in
                Label(part.text, systemImage: part.symbol).labelStyle(.titleAndIcon).lineLimit(1)
            }
        }
    }
}

/// In a movie's or episode's More, with more than one audio track, the pick of the one play starts with.
public struct AudioPicker: View {
    let cuts: EditionChoice

    public init(cuts: EditionChoice) { self.cuts = cuts }

    public var body: some View {
        if let file = cuts.file, !cuts.audioChoices.isEmpty {
            let media = MediaSummary(file)
            Picker("Audio", selection: Binding(get: { cuts.audio?.id }, set: { cuts.audioTrackId = $0 })) {
                ForEach(cuts.audioChoices, id: \.id) { Text(media.label($0)).tag(Optional($0.id)) }
            }
            .pickerStyle(.menu)
        }
    }
}
