import Foundation
import RabbitEarsAPI

/// The tracks a player picks by the profile's languages where the server
/// does not: the audio of a file played whole, and the subtitles of a file
/// here, which holds every subtitle kept with it.
extension PlayerModel {
    /// The file's summary and the subtitles to show until some are picked
    /// in the menu: the server's pick for a stream it shapes, the profile's
    /// languages' for a file here. A file played whole plays the audio
    /// track asked for, else the one in the profile's language.
    func pickTracks(for stream: PlaybackStream) async -> (MediaSummary?, SubtitleChoice) {
        let languages = await profileLanguages()
        let summary =
            stream.mediaFileId == file?.id
            ? file : try? await replica?.read { [id = stream.mediaFileId] in try MediaSummary.read(id, $0) }
        playedLanguage = nil
        if stream.streamKind == .file, let audio = summary?.audio {
            let played = audio.first { $0.id == audioTrackId } ?? TrackPick.audio(audio, language: languages.audio)
            playedLanguage = played?.language
            if audioTrackId != nil || languages.audio != nil,
                let index = audio.firstIndex(where: { $0.id == played?.id })
            {
                output.selectAudio(at: index, of: audio.count)
            }
        }
        return (summary, subtitles(for: stream, language: languages.subtitle))
    }

    /// The sidecar a choice shows: the track picked, else a forced one in
    /// the profile's subtitle language, else one by the audio's.
    func sidecar(for choice: SubtitleChoice, in stream: PlaybackStream) -> Components.Schemas.Sidecar? {
        if case .track(let id) = choice { return stream.sidecars.first { $0.trackId == id } }
        let forced = stream.sidecars.filter(\.forced)
        func pick(_ language: String?) -> Components.Schemas.Sidecar? {
            TrackPick.subtitle(forced, language: language, audio: playedLanguage) { ($0.language, $0.forced) }
        }
        return pick(languages?.subtitle) ?? pick(nil)
    }

    private func profileLanguages() async -> ProfileLanguages {
        if let languages { return languages }
        let read = try? await replica?.read { [profileId] in try ProfileLanguages.read(profileId, $0) }
        let languages = read ?? ProfileLanguages()
        self.languages = languages
        return languages
    }

    private func subtitles(for stream: PlaybackStream, language: String?) -> SubtitleChoice {
        guard stream.isOnDevice else {
            return stream.sidecars.first.map { $0.forced ? .forcedOnly : .track($0.trackId) } ?? .forcedOnly
        }
        let pick = TrackPick.subtitle(stream.sidecars, language: language, audio: playedLanguage) {
            ($0.language, $0.forced)
        }
        guard let pick else { return language == nil ? .forcedOnly : .off }
        return pick.forced ? .forcedOnly : .track(pick.trackId)
    }
}
