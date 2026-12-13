import AVFoundation
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct SubtitleOption {
    let value: PlayerModel.SubtitleChoice
    let title: String
    var detail: String?

    init(_ track: Track) {
        value = .track(track.id)
        title = Format.language(track.language) + (track.title.map { " \($0)" } ?? "")
        detail = track.title?.localizedCaseInsensitiveContains("SDH") == true ? "Includes sound cues" : nil
    }

    init(value: PlayerModel.SubtitleChoice, title: String, detail: String? = nil) {
        self.value = value
        self.title = title
        self.detail = detail
    }

    @MainActor
    static func choices(_ model: PlayerModel) -> [SubtitleOption] {
        [
            SubtitleOption(value: .off, title: "Off"),
            SubtitleOption(
                value: .forcedOnly, title: "Only for non-English",
                detail: "Shows the forced track when another language is spoken"),
        ] + model.subtitleTracks.filter { !$0.isForced }.map(SubtitleOption.init)
    }
}

extension PlayerSurface.Popup {
    @MainActor
    func selected(in model: PlayerModel) -> Int {
        switch self {
        case .quality: model.qualityOptions.firstIndex(where: \.selected) ?? 0
        case .subtitles: SubtitleOption.choices(model).firstIndex { $0.value == model.subtitleChoice } ?? 0
        }
    }
}

/// `[4K] [HDR] Direct play 38 Mb/s`, or `[1080p] Auto 8 Mb/s` while Auto picks the rung.
struct QualityPill: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 12) {
            if model.adjusting {
                Text("Adjusting…")
            } else if let stream = model.stream {
                let auto = stream.auto == true
                let rung =
                    model.rungInUse ?? RungInUse(height: stream.negotiated.height, bitrate: stream.negotiated.bitrate)
                let negotiated = stream.negotiated
                if auto {
                    Tag(text: Format.resolution(height: rung.height))
                } else {
                    Tag(text: Format.resolution(width: negotiated.width, height: negotiated.height))
                    if negotiated.hdrFormat != nil { Tag(text: "HDR") }
                }
                Text(auto ? "Auto" : Format.verdict(negotiated.verdict))
                Text(Format.bitrate(auto ? rung.bitrate : negotiated.bitrate)).fontWeight(.regular).opacity(0.65)
            }
        }
    }
}

struct QualityMenu: View {
    let model: PlayerModel
    var focus: FocusState<PlayerSurface.Focus?>.Binding
    let done: () -> Void

    var body: some View {
        PlayerMenu(heading: model.stream?.away == true ? "Away from home" : nil, width: 710) {
            ForEach(Array(model.qualityOptions.enumerated()), id: \.element.id) { index, option in
                MenuRow(
                    title: option.name, detail: option.detail, trailing: option.trailingLabel,
                    trailingColor: option.blocked
                        ? Theme.secondary : option.verdict == .directPlay ? Theme.green : Theme.amber,
                    selected: option.selected
                ) {
                    done()
                    Task { await model.selectQuality(option) }
                }
                .focused(focus, equals: .option(index))
                .disabled(option.blocked)
                .opacity(option.blocked ? 0.45 : 1)
            }
        }
    }
}

struct SubtitlesMenu: View {
    let model: PlayerModel
    var focus: FocusState<PlayerSurface.Focus?>.Binding
    let done: () -> Void

    var body: some View {
        PlayerMenu(heading: nil, width: 710) {
            ForEach(Array(SubtitleOption.choices(model).enumerated()), id: \.offset) { index, choice in
                MenuRow(title: choice.title, detail: choice.detail, selected: model.subtitleChoice == choice.value) {
                    done()
                    Task { await model.selectSubtitles(choice.value) }
                }
                .focused(focus, equals: .option(index))
            }
        }
    }
}

struct EditionMenu: View {
    @Bindable var cuts: EditionChoice

    var body: some View {
        if cuts.offered {
            Menu {
                Picker("Edition", selection: $cuts.editionId) {
                    ForEach(cuts.editions, id: \.id) { Text(Editions.label($0)).tag(Optional($0.id)) }
                }
            } label: {
                HStack(spacing: 16) {
                    Text(cuts.chosen?.name ?? "")
                    Image(systemName: "chevron.down").font(.system(size: 20, weight: .bold))
                }
            }
            .buttonStyle(TVButtonStyle())
            .accessibilityLabel("Edition")
        }
    }
}

/// With more than one audio track, the pick of the one play starts with, beside the edition.
struct AudioMenu: View {
    let cuts: EditionChoice

    var body: some View {
        if let file = cuts.file, !cuts.audioChoices.isEmpty {
            let media = MediaSummary(file)
            Menu {
                Picker("Audio", selection: Binding(get: { cuts.audio?.id }, set: { cuts.audioTrackId = $0 })) {
                    ForEach(cuts.audioChoices, id: \.id) { Text(media.label($0)).tag(Optional($0.id)) }
                }
            } label: {
                Label(cuts.audio.map(media.label) ?? "Audio", systemImage: "speaker.wave.2").lineLimit(1)
            }
            .buttonStyle(TVButtonStyle())
            .accessibilityLabel("Audio")
        }
    }
}

struct PlayerMenu<Content: View>: View {
    let heading: String?
    let width: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let heading {
                Text(heading).font(.system(size: 26)).foregroundStyle(Theme.secondary)
                    .padding(EdgeInsets(top: 14, leading: 36, bottom: 8, trailing: 36))
            }
            content
        }
        .padding(.vertical, 12)
        .frame(width: width, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 28))
        .shadow(color: .black.opacity(0.6), radius: 40, y: 20)
    }
}

struct MenuRow: View {
    let title: String
    var detail: String?
    var trailing: String?
    var trailingColor = Theme.amber
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 20) {
                Image(systemName: "checkmark").font(.system(size: 26, weight: .bold)).frame(width: 30)
                    .opacity(selected ? 1 : 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 30, weight: .bold))
                    if let detail { Text(detail).font(.system(size: 26)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 20)
                if let trailing {
                    Text(trailing).font(.system(size: 28, weight: .bold)).foregroundStyle(trailingColor)
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle(radius: 18, scale: 1.02))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PlayerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 28, weight: .bold))
            .labelStyle(TVLabelStyle())
            .padding(.horizontal, 24)
            .frame(height: 64)
            .background(Theme.control, in: .capsule)
            .modifier(FocusLift(scale: 1.05))
    }
}

struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct VideoLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) { view.playerLayer.player = player }
}

final class PlayerLayerView: UIView {
    let playerLayer = AVPlayerLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
    }
}
