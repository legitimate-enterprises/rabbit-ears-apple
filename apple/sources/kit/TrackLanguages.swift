import Foundation
import GRDB
import RabbitEarsAPI

public typealias TrackLanguages = Components.Schemas.TrackLanguages

/// The tracks a player picks itself, as for a file played whole, by the
/// profile's languages as Account.audioLanguage and subtitleLanguage
/// describe; the server picks by them for every stream it shapes.
enum TrackPick {
    /// The first audio track in `language`, ignoring case; else, or blank, the file's default, else its first.
    static func audio(_ tracks: [Track], language: String?) -> Track? {
        if let language = present(language), let track = tracks.first(where: { same($0.language, language) }) {
            return track
        }
        return tracks.first(where: \.isDefault) ?? tracks.first
    }

    /// With `language` set: a full track in it under audio known to be in
    /// another, else a forced one in it; none when there is no such track.
    /// Blank: a forced track only, one in the audio's language first.
    static func subtitle<T>(
        _ tracks: [T], language: String?, audio: String?, of track: (T) -> (language: String?, forced: Bool)
    ) -> T? {
        guard let language = present(language) else {
            let forced = tracks.filter { track($0).forced }
            return forced.first { same(track($0).language, audio) } ?? forced.first
        }
        let foreign = present(audio).map { !same($0, "und") && !same($0, language) } ?? false
        return tracks.first { same(track($0).language, language) && track($0).forced != foreign }
    }

    private static func present(_ language: String?) -> String? { language?.isEmpty == false ? language : nil }

    private static func same(_ one: String?, _ other: String?) -> Bool {
        guard let one, let other else { return false }
        return one.caseInsensitiveCompare(other) == .orderedSame
    }
}

extension Account {
    /// A language picker's choices: `listed`, the library's, spelling
    /// `current` as the profile does and keeping it when the library no
    /// longer has it; blank is no choice.
    public static func languageChoices(_ listed: [String]?, keeping current: String?) -> [String] {
        guard let current, !current.isEmpty else { return listed ?? [] }
        let choices = (listed ?? []).map { $0.caseInsensitiveCompare(current) == .orderedSame ? current : $0 }
        return choices.contains(current) ? choices : choices + [current]
    }
}

/// A profile's default audio and subtitle languages; nil while blank.
struct ProfileLanguages: Sendable {
    var audio: String?
    var subtitle: String?

    static func read(_ profile: UID, _ db: Database) throws -> ProfileLanguages {
        let row = try Row.fetchOne(
            db, sql: "SELECT audio_language, subtitle_language FROM account WHERE id = ?", arguments: [profile])
        func set(_ column: String) -> String? { (row?[column] as String?).flatMap { $0.isEmpty ? nil : $0 } }
        return ProfileLanguages(audio: set("audio_language"), subtitle: set("subtitle_language"))
    }
}
