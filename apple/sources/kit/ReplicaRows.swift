import Foundation
import GRDB
import RabbitEarsAPI

/// Replica rows as the generated types the views read, field for field as
/// the server's responses carry them for the same rows.
enum ReplicaRows {
    /// The `column` profile_art names for item `key` as the profile bound at `me` is shown it.
    static func art(_ column: String, _ key: String, _ me: String) -> String {
        "(SELECT \(column) FROM profile_art WHERE account_id = \(me) AND item_id = \(key))"
    }

    /// Whether the profile bound at `me` may see the account in `person`: an
    /// account_visible pair names it, and the replica still holds its card.
    /// Every read of a person other than the active profile goes through it.
    static func sees(_ me: String, _ person: String) -> String {
        """
        EXISTS (SELECT 1 FROM account_visible av JOIN account_card ac ON ac.id = av.account_id
            WHERE av.profile_id = \(me) AND av.account_id = \(person))
        """
    }

    /// Whether the profile bound at `me` may see the household in
    /// `household`: it, or someone it sees, is in it. Another household's
    /// people are in it by their card alone.
    static func seesHousehold(_ me: String, _ household: String) -> String {
        """
        EXISTS (SELECT 1 FROM (SELECT account_id, household_id FROM membership
                UNION ALL SELECT id, household_id FROM account_card) hm
            WHERE hm.household_id = \(household) AND (hm.account_id = \(me) OR \(sees(me, "hm.account_id"))))
        """
    }

    /// Movies, shows, seasons and episodes as listItems answers them, over
    /// `item i`, its art bound to the profile at the first two parameters;
    /// a read adds its own condition on `i`.
    static let itemSQL = """
        SELECT \(art("poster_url", "i.id", "?")) AS poster_url, \(art("backdrop_url", "i.id", "?")) AS backdrop_url,
            i.id, i.library_id, i.parent_id, i.kind, i.parsed_title, i.sort_title, i.parsed_year, i.season_number,
            i.episode_number, i.added_at, i.audience, i.shown_audience, m.item_id IS NOT NULL AS described,
            m.provider, m.provider_id, m.status, m.title, m.overview, m.release_date, m.runtime_minutes,
            m.content_rating, m.poster_path, m.backdrop_path, m.fetched_at, sh.id AS show_id,
            COALESCE(NULLIF(sm.title, ''), sh.parsed_title) AS show_title,
            (SELECT COUNT(*) > 0 AND COUNT(*) = COUNT(uf.missing_at) FROM item_file ux
                JOIN media_file uf ON uf.id = ux.media_file_id WHERE ux.item_id = i.id) AS unavailable
        FROM item i LEFT JOIN item_shown m ON m.item_id = i.id
            LEFT JOIN item sp ON sp.id = i.parent_id AND i.kind = 'episode'
            LEFT JOIN item sh ON sh.id = CASE i.kind WHEN 'season' THEN i.parent_id WHEN 'episode' THEN sp.parent_id END
            LEFT JOIN item_shown sm ON sm.item_id = sh.id
        WHERE i.kind IN ('movie', 'show', 'season', 'episode')
        """

    /// The catalog items `condition` keeps, each with its genres and the art `profile` is shown.
    static func items(
        _ db: Database, _ condition: String, _ arguments: StatementArguments = [], for profile: UID
    ) throws -> [Item] {
        let rows = try Row.fetchAll(
            db, sql: "\(itemSQL) AND \(condition)", arguments: [profile, profile] + arguments)
        let genres = try genres(db, of: rows.map { $0["id"] })
        return rows.compactMap { item($0, genres: genres[$0["id"]] ?? []) }
    }

    /// Nil for a kind this build does not know.
    static func item(_ row: Row, genres: [Genre]) -> Item? {
        guard let kind = ItemKind(rawValue: row["kind"]) else { return nil }
        let rating: String? = text(row["content_rating"])
        var item = Item(
            id: row["id"], libraryId: row["library_id"], parentId: row["parent_id"], showId: row["show_id"],
            showTitle: row["show_title"], kind: kind, parsedTitle: row["parsed_title"], parsedYear: row["parsed_year"],
            seasonNumber: row["season_number"],
            episodeNumber: row["episode_number"], metadata: row["described"] ? metadata(row) : nil, genres: genres,
            // The replica carries neither audit instant; nothing reads them.
            addedAt: instant(row["added_at"]), createdAt: instant(row["added_at"]),
            modifiedAt: instant(row["added_at"]),
            unavailable: row["unavailable"] ? true : nil)
        (item.posterUrl, item.backdropUrl) = (row["poster_url"], row["backdrop_url"])
        if kind == .movie || kind == .show {
            let audience = (row["audience"] as String?).map(Audience.init(serverValue:))
            item.audience = audience.map { .init(value1: $0) }
            item.shownAudience = (row["shown_audience"] as String?).map(Audience.init(serverValue:)).map {
                .init(value1: $0)
            }
            item.kidsContent = audience.map { $0 == .kids } ?? kidsRatings[kind, default: []].contains(rating ?? "")
            item.sortTitle = row["sort_title"]
        }
        return item
    }

    static func watchState(_ row: Row) -> WatchState {
        WatchState(
            itemId: row["item_id"], positionMs: row["position_ms"], editionId: row["edition_id"],
            watched: row["watched"], playCount: row["play_count"],
            lastPlayedAt: (row["last_played_at"] as Int64?).map(instant), changedAt: instant(row["changed_at"]))
    }

    static func person(_ row: Row) -> Person {
        Person(
            id: row["id"], name: row["name"], tmdbId: row["tmdb_id"], profilePath: text(row["profile_path"]),
            headshotUrl: text(row["headshot_url"]))
    }

    /// The ratings that make a movie or show kids' content when no audience is set, as the server's item.KidsRatings.
    private static let kidsRatings: [ItemKind: [String]] = [.movie: ["G"], .show: ["TV-Y", "TV-Y7", "TV-G"]]

    private static func metadata(_ row: Row) -> Components.Schemas.ItemMetadata {
        .init(
            provider: text(row["provider"]).map(Components.Schemas.ItemMetadata.ProviderPayload.init(serverValue:)),
            providerId: row["provider_id"],
            status: .init(serverValue: row["status"]), title: text(row["title"]),
            overview: text(row["overview"]), releaseDate: day(row["release_date"]),
            runtimeMinutes: row["runtime_minutes"], contentRating: text(row["content_rating"]),
            posterPath: shown(text(row["poster_path"])), backdropPath: shown(text(row["backdrop_path"])),
            fetchedAt: (row["fetched_at"] as Int64?).map(instant))
    }

    /// An image path as the server shows it to all but an admin: TMDB's (`/<name>`) whole, and an address in the
    /// server's own store (`<store>/<name>`) by its file name.
    private static func shown(_ path: String?) -> String? {
        guard let path, !path.hasPrefix("/") else { return path }
        return path.split(separator: "/").last.map(String.init)
    }

    /// Each item's genres by name, as the server reads them.
    private static func genres(_ db: Database, of ids: [UID]) throws -> [UID: [Genre]] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT ig.item_id, g.id, g.name, g.tmdb_id FROM genre g JOIN item_genre_shown ig ON ig.genre_id = g.id
                WHERE ig.item_id IN (SELECT unhex(value, '-') FROM json_each(?)) ORDER BY g.name
                """, arguments: [json(ids)])
        return Dictionary(grouping: rows) { $0["item_id"] as UID }
            .mapValues { $0.map { Genre(id: $0["id"], name: $0["name"], tmdbId: $0["tmdb_id"]) } }
    }

    /// The argument for `<id column> IN (SELECT unhex(value, '-') FROM json_each(?))`,
    /// the one way to bind a list of ids: a JSON array of their strings.
    /// Text compared with a BLOB id matches nothing, so the unhex is required.
    static func json(_ ids: some Sequence<UID>) -> String {
        "[" + ids.map { "\"\($0)\"" }.joined(separator: ",") + "]"
    }

    /// An ORDER BY list run backwards: every term flips but an `… IS NULL` one, so the rows lacking that value
    /// stay last. Each list ends on an id, so the reversal is whole and pages as the forward order does.
    static func reversed(_ order: String) -> String {
        var (terms, term, depth) = ([String](), "", 0)
        for character in order {
            if character == "," && depth == 0 {
                terms.append(term)
                term = ""
                continue
            }
            if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            term.append(character)
        }
        return (terms + [term]).map { term in
            let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
            if term.hasSuffix(" IS NULL") { return term }
            return term.hasSuffix(" DESC") ? String(term.dropLast(5)) : term + " DESC"
        }
        .joined(separator: ", ")
    }

    /// An empty text is absent, as the server leaves it out.
    private static func text(_ value: String?) -> String? { value?.isEmpty == false ? value : nil }

    /// A release date the server sends only when it reads as a calendar day.
    private static func day(_ value: String?) -> String? {
        let style = Date.ISO8601FormatStyle().year().month().day()
        guard let value, let date = try? style.parse(value), style.format(date) == value else { return nil }
        return value
    }

    /// The replica's instants are Unix milliseconds.
    static func instant(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
}
