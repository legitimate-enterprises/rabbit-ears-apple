import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Where a title's Watch together stands, under its buttons: Join, the lobby
/// with Play Together and Leave, or In sync with Leave.
struct TogetherNotice: View {
    let model: WatchTogetherModel

    var body: some View {
        if let join = model.joinLabel {
            Button {
                Task { await model.join() }
            } label: {
                Label(join, systemImage: "person.2").frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.amber)
            .frame(minHeight: 44)
            .background(Theme.amber.opacity(0.12), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.amber, lineWidth: 1.5))
        } else if model.inLobby {
            lobby
        } else if let label = model.syncLabel {
            SyncChip(label: label, leave: { Task { await model.leave() } }).frame(maxWidth: .infinity)
        }
    }

    private var lobby: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(model.lobbyHeading ?? "", systemImage: "person.2")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.amber)
            HStack(spacing: 6) {
                ForEach(model.lobbyMembers) { member in
                    HStack(spacing: 6) {
                        Avatar(face: member.face, size: 20)
                        Text(member.name).font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.leading, 3).padding(.trailing, 10).frame(height: 26)
                    .background(.white.opacity(0.12), in: .capsule)
                }
            }
            Text("The lobby will stay open until someone presses play.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            HStack(spacing: 10) {
                Button {
                    Task { await model.playTogether() }
                } label: {
                    Label("Play Together", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                Button("Leave") { Task { await model.leave() } }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.amber.opacity(0.12), in: .rect(cornerRadius: 10))
    }
}

/// The banner offering the newest Watch together this device is not in.
struct TogetherBannerView: View {
    @Environment(AppModel.self) private var model
    let browser: Browser

    var body: some View {
        if let text = model.togetherBanner.text {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: -6) {
                        ForEach(model.togetherBanner.faces, id: \.id) { Avatar(face: $0, size: 28) }
                    }
                    Text(text).font(.system(size: 14, weight: .semibold))
                }
                HStack(spacing: 10) {
                    Button("Join") { Task { await join() } }.buttonStyle(PrimaryButtonStyle(height: 36))
                    Button("Dismiss") { model.togetherBanner.dismiss() }.buttonStyle(SecondaryButtonStyle(height: 36))
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card)
        }
    }

    private func join() async {
        guard let client = model.client else { return }
        guard let joined = await model.togetherBanner.join(client) else {
            return model.live.say(model.togetherBanner.error ?? "Couldn’t join Watch Together")
        }
        browser.open(joined.kind == .video ? .video(joined.itemId) : .item(joined.itemId))
    }
}

struct SyncChip: View {
    let label: String
    let leave: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.2")
            Text(label).lineLimit(1)
            Button("Leave", action: leave)
                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primary)
                .padding(.horizontal, 10).frame(height: 26).background(.white.opacity(0.16), in: .capsule)
        }
        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.green)
        .padding(.horizontal, 14).frame(minHeight: 44)
        .background(Theme.green.opacity(0.16), in: .rect(cornerRadius: 8))
    }
}

/// Over the paused player while a start waits for everyone: each device and how far along it is, marked as
/// the launch splash marks its steps.
struct WaitingCard: View {
    let devices: [WatchTogetherHoldDevice]

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text("Waiting for everyone").font(.system(size: 20, weight: .bold))
                Text("Playback starts when everyone is ready.").font(.system(size: 15))
                    .foregroundStyle(Theme.synopsis).padding(.top, 4).padding(.bottom, 16)
                ForEach(Array(devices.enumerated()), id: \.offset) { _, device in
                    HStack(spacing: 10) {
                        LaunchMark(
                            spinning: device.status == .starting || device.status == .buffering,
                            done: device.status == .ready)
                        Text(WatchTogetherModel.waitName(device)).lineLimit(1)
                        Text(WatchTogetherModel.waitDetails(device.status)).foregroundStyle(Theme.secondary)
                            .layoutPriority(1)
                    }
                    .font(.system(size: 15))
                    .frame(height: 28)
                    .opacity(device.status == .notResponding ? 0.45 : 1)
                }
            }
            .foregroundStyle(Theme.primary)
            .padding(24)
            .frame(maxWidth: 360, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .padding(24)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
