import Foundation
import RabbitEarsAPI

/// The line under a thumbnail, tile, poster or list row: every view takes it from here, never assembles its own.
extension Format {
    public static let separator = " · "

    /// The parts that exist, joined; a missing part leaves no separator behind.
    public static func joined(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: separator)
    }

    /// `1h 54m`, `2h`, `28m 12s`, `45s`: a unit of zero is left out; nil for no time at all.
    public static func duration(seconds: Int) -> String? {
        guard seconds > 0 else { return nil }
        let units = [(seconds / 3600, "h"), (seconds / 60 % 60, "m"), (seconds % 60, "s")]
        return units.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: " ")
    }

    /// A runtime known only in minutes never shows seconds.
    public static func duration(minutes: Int?) -> String? { minutes.flatMap { duration(seconds: $0 * 60) } }

    public static func duration(ms: Int64?) -> String? { ms.flatMap { duration(seconds: Int(($0 + 500) / 1000)) } }

    /// `Oct 1, 1999` from the API's calendar day; nil when missing or unreadable.
    public static func airDate(_ text: String?) -> String? {
        guard let text,
            let date = try? Date(String(text.prefix(10)), strategy: .iso8601.year().month().day())
        else { return nil }
        // A calendar day is parsed as midnight UTC; read it back in UTC so no zone shifts the day.
        return date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: "en_US"), timeZone: .gmt))
    }

    /// `1h 54m · 2024`.
    public static func movie(_ item: Item) -> String {
        joined([duration(minutes: item.metadata?.runtimeMinutes), Catalog.year(item).map(String.init)])
    }

    /// `49m · 3 seasons`.
    public static func show(_ item: Item, _ catalog: Catalog) -> String {
        let seasons = catalog.seasonCount(item)
        return joined([
            duration(minutes: item.metadata?.runtimeMinutes), seasons > 0 ? count(seasons, "season") : nil,
        ])
    }

    /// A season without a runtime of its own takes its show's, then its first episode's.
    static func seasonRuntime(_ item: Item, _ catalog: Catalog) -> String? {
        duration(
            minutes: item.metadata?.runtimeMinutes ?? catalog.show(of: item)?.metadata?.runtimeMinutes
                ?? catalog.children(of: item.id).first?.metadata?.runtimeMinutes)
    }

    /// The season's own year, else its first episode's.
    static func seasonYear(_ item: Item, _ catalog: Catalog) -> Int? {
        Catalog.year(item) ?? catalog.children(of: item.id).first.flatMap(Catalog.year)
    }

    /// `49m · 8 episodes · 2022`.
    public static func season(_ item: Item, _ catalog: Catalog) -> String {
        let episodes = catalog.children(of: item.id)
        return joined([
            seasonRuntime(item, catalog), episodes.isEmpty ? nil : count(episodes.count, "episode"),
            seasonYear(item, catalog).map(String.init),
        ])
    }

    /// In context, on its own show's or season's pages, an episode says when it aired: `28m · Oct 31, 1999`;
    /// anywhere else it names its show: `28m · Silicon Valley`, from the catalog, else from the API's `showTitle`.
    /// `left` is an in-progress marker already shown.
    public static func episode(_ item: Item, _ catalog: Catalog, inContext: Bool, left: String? = nil) -> String {
        joined([
            duration(minutes: item.metadata?.runtimeMinutes),
            inContext
                ? airDate(item.metadata?.releaseDate) : catalog.show(of: item).map(Catalog.title) ?? item.showTitle,
            left,
        ])
    }

    /// The subline of a movie, show, season or episode; an episode's carries `Xm left` while in progress.
    public static func subline(_ item: Item, _ catalog: Catalog, inContext: Bool = false) -> String {
        switch item.kind {
        case .show: show(item, catalog)
        case .season: season(item, catalog)
        case .episode:
            episode(
                item, catalog, inContext: inContext,
                left: catalog.remainingMs(item.id).map { remaining(ms: $0) })
        default: movie(item)
        }
    }

    /// `18m · yesterday · ThePrimeagen`; on the channel's own page the channel is left out.
    public static func video(
        _ video: YouTubeVideo, inChannel: Bool = false, now: Date = .now, calendar: Calendar = .current
    ) -> String {
        joined([
            duration(ms: video.durationMs), video.publishedOn.map { published($0, now: now, calendar: calendar) },
            inChannel ? nil : video.channelTitle,
        ])
    }
}
