import CryptoKit
import Foundation
import GRDB
import RabbitEarsAPI

public typealias ActiveOccasion = Components.Schemas.ActiveOccasion

extension ActiveOccasion {
    /// The server's playful phrase for a Home row, else the occasion's name.
    public var rowTitle: String {
        guard let headline, !headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return name }
        return headline
    }
}

/// One in-season occasion and its titles the profile browses.
public struct OccasionShelf: Identifiable, Sendable {
    public let occasion: ActiveOccasion
    public let items: [Item]
    public var id: UID { occasion.id }
    /// What the occasion is called on its own screen and in labels.
    public var name: String { occasion.name }
}

/// The occasions in season on the device's calendar day, as the server
/// would list them, and their titles the profile browses.
enum OccasionsModel {
    /// Titles in each occasion's row on a details page.
    static let shelfLimit = 20

    /// A row of each occasion's titles the profile browses, in the order
    /// given; one left with no title but `excluding` is left out. A row's
    /// titles, and which of them it holds, are shuffled by `day`, so they
    /// stay put through a day and turn over with the next.
    static func shelves(
        of active: [ActiveOccasion], on day: String, _ profile: UID, _ db: Database, excluding itemId: UID? = nil
    ) throws -> [OccasionShelf] {
        try active.map { occasion in
            let browsed = try UID.fetchAll(
                db,
                sql: "SELECT item_id FROM occasion_member WHERE occasion_id = ? AND item_id \(ReplicaRows.browsedBy)",
                arguments: [occasion.id, profile])
            let ids = browsed.filter { $0 != itemId }
                .map { (Array(SHA256.hash(data: Data("\(day) \(occasion.id) \($0)".utf8))), $0) }
                .sorted { $0.0.lexicographicallyPrecedes($1.0) }.map(\.1)
            return OccasionShelf(
                occasion: occasion,
                items: try ReplicaRows.items(db, ids: Array(ids.prefix(shelfLimit)), for: profile))
        }
        .filter { !$0.items.isEmpty }
    }

    /// An occasion's titles the profile browses, as listItems pages them by title.
    static func members(
        _ occasion: UID, _ profile: UID, _ db: Database, limit: Int, offset: Int
    ) throws -> [Item] {
        try ReplicaRows.items(
            db,
            "i.id IN (SELECT item_id FROM occasion_member WHERE occasion_id = ?) AND i.id \(ReplicaRows.browsedBy)"
                + " ORDER BY \(ReplicaRows.titleOrder) LIMIT ? OFFSET ?", [occasion, profile, limit, offset],
            for: profile)
    }

    /// listActiveOccasions: the occasions in season on `day` holding a
    /// title the profile browses, `itemId` among them when given, nearest
    /// their anchor first, then by name, each titled by a random phrase.
    static func active(
        on day: String, _ profile: UID, _ db: Database, holding itemId: UID? = nil
    ) throws -> [ActiveOccasion] {
        guard let date = calendarDay(day) else { return [] }
        var holidays: [String: [Date]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT key, day FROM holiday_date") {
            if let date = calendarDay(row["day"]) { holidays[row["key"], default: []].append(date) }
        }
        var phrases: [UID: [String]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT occasion_id, phrase FROM occasion_phrase") {
            phrases[row["occasion_id"], default: []].append(row["phrase"])
        }
        var found: [(ActiveOccasion, Int)] = []
        for row in try Row.fetchAll(db, sql: "SELECT * FROM occasion ORDER BY name, id") {
            let id: UID = row["id"]
            let holiday = (row["holiday"] as String?).flatMap { $0.isEmpty ? nil : holidays[$0, default: []] }
            let (month, monthDay): (Int, Int) = (row["month"] ?? 0, row["day"] ?? 0)
            guard
                let window = window(
                    on: date, before: row["days_before"], after: row["days_after"],
                    anchor: { anchor(in: $0, holiday: holiday, month: month, day: monthDay) }),
                try Bool.fetchOne(
                    db,
                    sql: """
                        SELECT 1 FROM occasion_member WHERE occasion_id = ? AND (?2 IS NULL OR item_id = ?2)
                            AND item_id \(ReplicaRows.browsedBy) LIMIT 1
                        """, arguments: [id, itemId, profile]) == true
            else { continue }
            let colors = (row["color1"] as String?).map {
                [$0, row["color2"] as String? ?? "", row["color3"] as String? ?? ""]
            }
            found.append(
                (
                    ActiveOccasion(
                        id: id, name: row["name"], headline: phrases[id]?.randomElement(), colors: colors,
                        wash: .init(
                            strength: row["wash_strength"], brightness: row["wash_brightness"],
                            sharpness: row["wash_sharpness"], reach: row["wash_reach"]),
                        anchorDate: text(window.anchor), firstDate: text(window.first), lastDate: text(window.last)),
                    window.distance
                ))
        }
        return found.enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.map(\.element.0)
    }

    struct Window {
        let anchor: Date
        let first: Date
        let last: Date
        let distance: Int
    }

    /// occasion.On: the window of the occasion containing `date`, if any,
    /// with `anchor` giving its anchor in a year. A window may start or end
    /// in the year next to its anchor's.
    static func window(on date: Date, before: Int, after: Int, anchor: (Int) -> Date?) -> Window? {
        let year = utc.component(.year, from: date)
        for candidate in year - 1...year + 1 {
            guard let anchor = anchor(candidate),
                let first = utc.date(byAdding: .day, value: -before, to: anchor),
                let last = utc.date(byAdding: .day, value: after, to: anchor), first <= date, date <= last,
                let distance = utc.dateComponents([.day], from: min(date, anchor), to: max(date, anchor)).day
            else { continue }
            return Window(anchor: anchor, first: first, last: last, distance: distance)
        }
        return nil
    }

    /// A holiday's anchor in `year` is its date that year, as `holiday`
    /// lists them; else month and day, none in a year without that day.
    static func anchor(in year: Int, holiday: [Date]?, month: Int, day: Int) -> Date? {
        if let holiday { return holiday.first { utc.component(.year, from: $0) == year } }
        guard let made = utc.date(from: DateComponents(year: year, month: month, day: day)),
            utc.component(.day, from: made) == day
        else { return nil }
        return made
    }

    /// Calendar days are worked at midnight UTC, as the server does.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private static func calendarDay(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func text(_ date: Date) -> String { day(date, in: utc.timeZone) }

    /// `YYYY-MM-DD` on the device's calendar day, whatever its locale or calendar.
    static func day(_ date: Date, in timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}

extension CatalogModel {
    /// Every title the profile browses in an occasion, a page at a time, for its own screen.
    public func occasionMembers(_ id: UID) -> Pager<Item> {
        Pager { [replica, profileId] offset in
            let start = offset ?? 0
            let page = try await replica.read {
                try OccasionsModel.members(id, profileId, $0, limit: 201, offset: start)
            }
            return (Array(page.prefix(200)), page.count > 200 ? start + 200 : nil)
        }
    }

    /// A details page's rows: each occasion in season the title is in, with its other titles.
    public func occasionRows(
        containing itemId: UID, now: Date = Date(), timeZone: TimeZone = .current
    ) async -> [OccasionShelf] {
        let day = OccasionsModel.day(now, in: timeZone)
        return
            (try? await replica.read { [profileId] db in
                try OccasionsModel.shelves(
                    of: try OccasionsModel.active(on: day, profileId, db, holding: itemId), on: day, profileId, db,
                    excluding: itemId)
            }) ?? []
    }
}
