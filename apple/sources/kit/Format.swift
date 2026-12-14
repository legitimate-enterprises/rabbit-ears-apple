import Foundation
import RabbitEarsAPI

/// The short strings shown for times, rates and qualities.
public enum Format {
    public static func runtime(minutes: Int) -> String {
        let (hours, rest) = (minutes / 60, minutes % 60)
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// "Friends today", "Friends 38d" or "Friends 2y": whole days since `since`, none before it, in years from 365.
    public static func friendship(since: Date, now: Date = Date()) -> String {
        let days = max(0, Int((now.timeIntervalSince(since) / 86_400).rounded(.down)))
        return switch days {
        case 0: "Friends today"
        case ..<365: "Friends \(days)d"
        default: "Friends \(days / 365)y"
        }
    }

    public static func remaining(ms: Int64) -> String {
        "\(runtime(minutes: Int((ms + 30_000) / 60_000))) left"
    }

    public static func clock(seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    /// `HH:mm` for minutes into the day.
    public static func timeOfDay(minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    public static func bitrate(_ bitsPerSecond: Int64) -> String {
        if bitsPerSecond < 1_000_000 { return "\(bitsPerSecond / 1000) kb/s" }
        let mbps = Double(bitsPerSecond) / 1_000_000
        return mbps >= 10 || mbps == mbps.rounded()
            ? "\(Int(mbps.rounded())) Mb/s" : String(format: "%.1f Mb/s", mbps)
    }

    /// `4K` or `<rows>p` named by the nearest standard row count, so a 2.39:1
    /// 1080p file reads 1080p.
    public static func resolution(width: Int, height: Int) -> String {
        let rows = max(height, width * 9 / 16)
        if rows >= 2000 { return "4K" }
        let standard = [1440, 1080, 720, 576, 480, 360, 240]
        return "\(standard.first { rows >= $0 * 9 / 10 } ?? rows)p"
    }

    /// A file's quality by the server's bands (width or height), so 1920x804 reads 1080p.
    public static func quality(width: Int, height: Int) -> String {
        Editions.quality(width: width, height: height) ?? "SD"
    }

    public static func resolution(height: Int) -> String {
        resolution(width: height * 16 / 9, height: height)
    }

    public static func verdict(_ verdict: Components.Schemas.Verdict) -> String {
        switch verdict {
        case .directPlay: "Direct play"
        case .remux: "Remux"
        case .audioTranscode: "Audio transcode"
        case .videoTranscode: "Transcode"
        case .unknown: ""
        }
    }

    /// With `auto`, the rung the player is on and Auto in place of the verdict.
    public static func pill(_ negotiated: Components.Schemas.Negotiated, auto: RungInUse? = nil) -> String {
        if let auto {
            return [resolution(height: auto.height), "Auto", bitrate(auto.bitrate)].joined(separator: " · ")
        }
        var quality = resolution(width: negotiated.width, height: negotiated.height)
        if negotiated.hdrFormat != nil { quality += " HDR" }
        return [quality, verdict(negotiated.verdict), bitrate(negotiated.bitrate)].filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// The details line: `Direct play on this device`, or how the server must convert; nothing for a
    /// verdict this client does not know.
    public static func playability(_ verdict: Components.Schemas.Verdict) -> String {
        verdict.isKnown ? "\(Self.verdict(verdict)) on this device" : ""
    }

    public static func episodeCode(_ item: Item) -> String {
        "S\(item.seasonNumber ?? 0) E\(item.episodeNumber ?? 0)"
    }

    /// The episode's title, or nil when it is only the code the server gives an untitled episode (`S01E05`).
    public static func episodeTitle(_ item: Item) -> String? {
        let title = Catalog.title(item)
        let parts = title.uppercased().filter { !$0.isWhitespace }.dropFirst().split(separator: "E")
        if title.uppercased().first(where: { !$0.isWhitespace }) == "S", parts.count == 2,
            Int(parts[0]) == (item.seasonNumber ?? 0), Int(parts[1]) == (item.episodeNumber ?? 0)
        {
            return nil
        }
        return title
    }

    /// `1 title`, `12 titles`; every noun counted here takes an s.
    public static func count(_ count: Int, _ noun: String) -> String {
        count == 1 ? "1 \(noun)" : "\(count) \(noun)s"
    }

    public static func language(_ code: String?) -> String {
        guard let code, hasLanguage(code) else { return "Unknown" }
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code.uppercased()
    }

    static func hasLanguage(_ code: String?) -> Bool { code.map { !$0.isEmpty && $0 != "und" } ?? false }
}

extension String {
    /// The longest run of whole characters from the start within `limit`
    /// Unicode scalars, which is what the spec's maxLength counts.
    func prefix(scalars limit: Int) -> String {
        var count = 0
        let end = firstIndex { character in
            count += character.unicodeScalars.count
            return count > limit
        }
        return String(self[..<(end ?? endIndex)])
    }
}
