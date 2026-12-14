import Foundation
import RabbitEarsAPI

/// A text subtitle track as an HLS subtitle rendition, which an AirPlay
/// receiver draws itself. The server lists every text subtitle track of the
/// file as one, in the file's order, named by its title, else its language.
public struct SubtitleRendition: Equatable, Sendable {
    /// Where the track is among the file's text subtitle tracks, of `count`.
    let position: Int
    let count: Int
    let name: String?
    let language: String?

    /// Nil for a track that is not one of the file's text subtitles.
    init?(track id: UID, in tracks: [Track]) {
        let text = tracks.filter { $0.kind == .subtitle && $0.subtitleIsText == true }
        guard let position = text.firstIndex(where: { $0.id == id }) else { return nil }
        (self.position, count) = (position, text.count)
        name = text[position].title ?? text[position].language
        language = text[position].language
    }

    /// The option to select among a legible group's, each given by its name
    /// and language tag: by position while the group holds one option per
    /// text track, else the one of the same name and language.
    public func index(in options: [(name: String, language: String?)]) -> Int? {
        if options.count == count { return position }
        return options.firstIndex { $0.name == name && Self.code($0.language) == Self.code(language) }
    }

    /// `eng` and `en` alike.
    private static func code(_ tag: String?) -> String? {
        tag.map { Locale.Language(identifier: $0).languageCode?.identifier(.alpha2) ?? $0 }
    }
}
