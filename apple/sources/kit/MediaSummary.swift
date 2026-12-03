import Foundation
import GRDB
import RabbitEarsAPI

public typealias Track = Components.Schemas.Track

/// What the details screens and the player say about one media file's tracks.
public struct MediaSummary: Sendable {
    public let id: UID
    public let tracks: [Track]
    public let chapters: [Components.Schemas.Chapter]
    let bitrate: Int64?
    let sizeBytes: Int64
    /// The file's base name, which only the server's listing gives; the replica holds none.
    let name: String?

    public init(_ file: Components.Schemas.MediaFile) {
        self.init(
            id: file.id, tracks: file.tracks, chapters: file.chapters, bitrate: file.bitrate,
            sizeBytes: file.sizeBytes, name: URL(fileURLWithPath: file.path).lastPathComponent)
    }

    init(
        id: UID, tracks: [Track], chapters: [Components.Schemas.Chapter], bitrate: Int64?, sizeBytes: Int64,
        name: String?
    ) {
        self.id = id
        self.tracks = tracks
        self.chapters = chapters
        self.bitrate = bitrate
        self.sizeBytes = sizeBytes
        self.name = name
    }

    public var video: Track? { tracks.first { $0.kind == .video } }
    public var audio: [Track] { tracks.filter { $0.kind == .audio } }
    public var subtitles: [Track] { tracks.filter { $0.kind == .subtitle } }
    public var defaultAudio: Track? { audio.first(where: \.isDefault) ?? audio.first }

    public var tags: [String] {
        guard let video, let width = video.width, let height = video.height else { return [] }
        var tags: [String] = []
        if Format.resolution(width: width, height: height) == "4K" { tags.append("4K") }
        if video.hdrFormat != nil { tags.append("HDR") }
        return tags
    }

    /// Such as `4K HDR10 · HEVC · 38 Mb/s`.
    public var videoLine: String? {
        guard let video else { return nil }
        var quality = Format.resolution(width: video.width ?? 0, height: video.height ?? 0)
        if let hdr = video.hdrFormat { quality += " " + Self.hdrNames[hdr, default: "HDR"] }
        var parts = [quality, video.codec.uppercased()]
        if let bitrate { parts.append(Format.bitrate(bitrate)) }
        return parts.joined(separator: " · ")
    }

    /// Every subtitle label when there are three tracks or fewer; past that, the English
    /// labels and a count of the other languages, or the count alone with no English
    /// unless that is one language.
    public var subtitleLine: String {
        let labels = Self.distinct(subtitles.map(label))
        let english = subtitles.filter { Self.isEnglish($0.language) }
        let others = Set(subtitles.filter { !Self.isEnglish($0.language) }.map { Format.language($0.language) })
        guard subtitles.count > 3, !(english.isEmpty && others.count == 1) else {
            return labels.joined(separator: ", ")
        }
        if english.isEmpty { return "\(others.count) languages" }
        var parts = Self.distinct(english.map(label))
        if !others.isEmpty { parts.append("+\(others.count) other language" + (others.count == 1 ? "" : "s")) }
        return parts.joined(separator: ", ")
    }

    public var fileLine: String {
        let size = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .decimal)
        return name.map { "\($0) · \(size)" } ?? size
    }

    /// `English · 5.1` for audio; `English SDH` or `English (forced)` for subtitles.
    public func label(_ track: Track) -> String {
        let language = Format.language(track.language)
        if track.kind == .audio {
            let channels = track.channels.map { Self.channelNames[$0] ?? "\($0) ch" } ?? track.codec.uppercased()
            return "\(language) · \(channels)"
        }
        var label = language
        if let title = track.title {
            label = title.localizedCaseInsensitiveContains(language) ? title : "\(language) \(title)"
        }
        if track.isForced { label += " (forced)" }
        return label
    }

    static func isEnglish(_ code: String?) -> Bool {
        let base = code?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        return base == "en" || base == "eng"
    }

    static func distinct(_ labels: [String]) -> [String] {
        var seen: Set<String> = []
        return labels.filter { seen.insert($0).inserted }
    }

    static let hdrNames: [Components.Schemas.HdrFormat: String] = [
        .hdr10: "HDR10", .hdr10plus: "HDR10+", .dolbyVision: "Dolby Vision", .hlg: "HLG",
    ]
    static let channelNames = [1: "Mono", 2: "Stereo", 6: "5.1", 8: "7.1"]
}

extension MediaSummary {
    /// getMediaFile as the replica holds it; nil for a file it does not hold.
    static func read(_ id: UID, _ db: Database) throws -> MediaSummary? {
        guard
            let file = try Row.fetchOne(
                db, sql: "SELECT size_bytes, bitrate FROM media_file WHERE id = ?", arguments: [id])
        else { return nil }
        let tracks = try Row.fetchAll(
            db, sql: "SELECT * FROM track WHERE media_file_id = ? ORDER BY stream_index", arguments: [id]
        ).compactMap { row -> Track? in
            guard let kind = Components.Schemas.TrackKind(rawValue: row["kind"]) else { return nil }
            return Track(
                id: row["id"], streamIndex: row["stream_index"], kind: kind, codec: row["codec"],
                profile: row["profile"], level: row["level"], language: row["language"], title: row["title"],
                isDefault: row["is_default"], isForced: row["is_forced"], bitrate: row["bitrate"],
                width: row["width"], height: row["height"], frameRate: row["frame_rate"], bitDepth: row["bit_depth"],
                pixelFormat: row["pixel_format"], colorPrimaries: row["color_primaries"],
                colorTransfer: row["color_transfer"],
                hdrFormat: (row["hdr_format"] as String?).flatMap(Components.Schemas.HdrFormat.init),
                channels: row["channels"], channelLayout: row["channel_layout"], sampleRate: row["sample_rate"],
                subtitleIsText: row["subtitle_is_text"])
        }
        let chapters = try Row.fetchAll(
            db, sql: "SELECT * FROM chapter WHERE media_file_id = ? ORDER BY position", arguments: [id]
        ).map {
            Components.Schemas.Chapter(
                id: $0["id"], position: $0["position"], startMs: $0["start_ms"], endMs: $0["end_ms"],
                title: $0["title"])
        }
        return MediaSummary(
            id: id, tracks: tracks, chapters: chapters, bitrate: file["bitrate"], sizeBytes: file["size_bytes"],
            name: nil)
    }
}

extension CatalogModel {
    /// The item's first file as listMediaFiles orders them, largest first;
    /// nil when it has none or the profile may not see it.
    public func media(of item: Item.ID) async -> MediaSummary? {
        try? await replica.read { [profileId] db in
            let first = try UID.fetchOne(
                db,
                sql: """
                    SELECT f.id FROM item_file x JOIN media_file f ON f.id = x.media_file_id
                    WHERE x.item_id = ? AND x.item_id \(ReplicaRows.seenBy)
                    ORDER BY f.size_bytes DESC, f.id LIMIT 1
                    """, arguments: [item, profileId])
            return try first.flatMap { try MediaSummary.read($0, db) }
        }
    }
}

extension PlayerModel {
    /// Every subtitle track of the file in play, text or bitmap; the
    /// stream's sidecars hold only the one being drawn. A file on the device
    /// shows only the sidecars downloaded with it.
    public var subtitleTracks: [Track] {
        if let stream, stream.isOnDevice { return stream.sidecarTracks }
        return file?.subtitles ?? []
    }
}
