import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Keeps one Watch together model polling for as long as a details page is
/// on screen, wherever the player is.
struct TogetherPolling: ViewModifier {
    @Environment(AppModel.self) private var app
    /// Nil while a container page has nothing to play.
    let itemId: UID?
    @Binding var together: WatchTogetherModel?
    /// Opens the player at the shared position when the other member starts it.
    let start: (Int64, WatchTogetherModel) -> Void

    func body(content: Content) -> some View {
        content.task(id: itemId) {
            guard let itemId, let model = app.watchTogether(itemId: itemId) else { return }
            model.onStart = { [weak model] position in if let model { start(position, model) } }
            together = model
            await model.run()
            together = nil
        }
    }
}

extension View {
    func watchTogether(
        itemId: UID?, model: Binding<WatchTogetherModel?>, start: @escaping (Int64, WatchTogetherModel) -> Void
    ) -> some View {
        modifier(TogetherPolling(itemId: itemId, together: model, start: start))
    }
}

/// The details row's Watch Together control: Leave in the lobby, the
/// in-sync chip once it plays, Join, or Watch together to open a lobby.
struct TogetherControl: View {
    let together: WatchTogetherModel?

    var body: some View {
        if let together {
            Group {
                if together.inLobby {
                    Button("Leave") { Task { await together.leave() } }.buttonStyle(SecondaryButtonStyle())
                } else if let label = together.syncLabel {
                    HStack(spacing: 8) {
                        Image(systemName: "person.2")
                        Text(label)
                        Button("Leave") { Task { await together.leave() } }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.primary).padding(.horizontal, 8).padding(.vertical, 2)
                            .background(.white.opacity(0.14), in: .capsule)
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.green)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Theme.green.opacity(0.16), in: .rect(cornerRadius: 8))
                } else if let label = together.joinLabel {
                    Button {
                        Task { await together.join() }
                    } label: {
                        Label(label, systemImage: "person.2")
                    }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.amber)
                    .padding(.horizontal, 14).frame(height: 32)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.amber, lineWidth: 1.5))
                }
            }
            .fixedSize()
        }
    }
}

/// Who is in the lobby while nobody has pressed play.
struct TogetherLobby: View {
    let together: WatchTogetherModel?

    var body: some View {
        if let together, together.inLobby, let heading = together.lobbyHeading {
            VStack(alignment: .leading, spacing: 10) {
                Label(heading, systemImage: "person.2").font(.system(size: 14, weight: .bold))
                Flow {
                    ForEach(together.lobbyMembers) { member in
                        HStack(spacing: 6) {
                            Avatar(face: member.face, size: 20)
                            Text(member.name).font(.system(size: 13, weight: .semibold))
                        }
                        .padding(.leading, 3).padding(.trailing, 12).frame(height: 26)
                        .background(.white.opacity(0.1), in: .capsule)
                    }
                }
                Text("The lobby will stay open until someone presses play.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            .padding(14)
            .frame(maxWidth: 560, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.amber.opacity(0.5), lineWidth: 1))
        }
    }
}

/// Across the top of the window: the newest open Watch Together this device
/// is not in, with Join, which opens the title's details, and Dismiss.
struct TogetherBanner: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser

    var body: some View {
        let banner = app.togetherBanner
        if browser.playing == nil, let text = banner.text {
            HStack(spacing: 12) {
                HStack(spacing: -6) { ForEach(banner.faces, id: \.id) { Avatar(face: $0, size: 24) } }
                Text(text).font(.system(size: 13)).lineLimit(2)
                Spacer(minLength: 0)
                Button("Join") { join(banner) }.buttonStyle(PrimaryButtonStyle())
                Button("Dismiss", action: banner.dismiss).buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Theme.raised)
            .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
        }
    }

    private func join(_ banner: WatchTogetherBanner) {
        guard let client = app.client else { return }
        Task {
            guard let joined = await banner.join(client) else {
                return app.live.say(banner.error ?? "Couldn't join the Watch Together.")
            }
            browser.open(joined.kind == .video ? .video(joined.itemId) : .item(joined.itemId))
        }
    }
}

struct TogetherPlayerChip: View {
    let together: WatchTogetherModel

    var body: some View {
        if let label = together.syncLabel {
            HStack(spacing: 8) {
                Image(systemName: "person.2")
                Text(label)
                Button("Leave") { Task { await together.leave() } }
                    .buttonStyle(.plain).foregroundStyle(Theme.primary)
                    .padding(.horizontal, 8).padding(.vertical, 2).background(.white.opacity(0.14), in: .capsule)
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.green)
            .padding(.horizontal, 14).frame(height: 36)
            .background(Theme.green.opacity(0.16), in: .capsule)
        }
    }
}

/// "Helga paused" or "Jason left", over the video whether or not the controls show.
struct TogetherNotice: View {
    let together: WatchTogetherModel

    var body: some View {
        if let text = together.leftNotice ?? together.pausedNotice {
            Label(text, systemImage: together.leftNotice == nil ? "pause.fill" : "person.2")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14).frame(height: 32)
                .background(.black.opacity(0.6), in: .capsule)
        }
    }
}

extension View {
    /// Leaving the player while others watch on: Keep Watching, the
    /// default, Leave Watch Together, or End for All.
    func leavingAlert(
        _ stillWatching: Binding<String?>, leave: @escaping () -> Void, endForAll: @escaping () -> Void
    ) -> some View {
        alert(
            "Leaving the player",
            isPresented: Binding(
                get: { stillWatching.wrappedValue != nil }, set: { if !$0 { stillWatching.wrappedValue = nil } }),
            presenting: stillWatching.wrappedValue
        ) { _ in
            Button("Keep Watching", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Leave Watch Together", action: leave)
            Button("End for All", role: .destructive, action: endForAll)
        } message: { text in
            Text(text)
        }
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
                Text("Waiting for everyone").font(.system(size: 17, weight: .bold))
                Text("Playback starts when everyone is ready.").font(.system(size: 13))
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
                    .font(.system(size: 13))
                    .frame(height: 24)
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
