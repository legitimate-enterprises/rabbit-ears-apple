import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

private struct StatePill: View {
    let text: String
    let color: Color
    var icon: String?

    var body: some View {
        HStack(spacing: 14) {
            if let icon {
                Image(systemName: icon).font(.system(size: 26, weight: .semibold))
            } else {
                Circle().fill(color).frame(width: 14, height: 14)
            }
            Text(text).font(.system(size: 30, weight: .bold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 28)
        .frame(minHeight: 76)
        .background(color.opacity(0.18), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// A details page's actions with Watch Together's row under them, or the lobby in their place.
struct TogetherActions<Actions: View>: View {
    let together: WatchTogetherModel?
    @ViewBuilder let actions: Actions

    var body: some View {
        if let together, together.inLobby {
            TogetherLobby(together: together).padding(.top, 32)
        } else {
            actions
            if let together { TogetherButtons(together: together) }
        }
        if let error = together?.error {
            Text(error).font(.system(size: 28)).foregroundStyle(Theme.synopsis).padding(.top, 24)
        }
    }
}

/// A row of its own under the details actions, which leave no room for it.
private struct TogetherButtons: View {
    let together: WatchTogetherModel

    var body: some View {
        HStack(spacing: 24) {
            if let join = together.joinLabel {
                Button {
                    Task { await together.join() }
                } label: {
                    Label(join, systemImage: "person.2")
                }
                .buttonStyle(TVButtonStyle())
            } else if let label = together.syncLabel {
                StatePill(text: label, color: Theme.green, icon: "person.2")
                Button("Leave") { Task { await together.leave() } }.buttonStyle(TVButtonStyle())
            }
        }
        .padding(.top, 24)
        .focusSection()
    }
}

/// In place of the details actions until someone plays: who is here, Play Together and Leave.
private struct TogetherLobby: View {
    let together: WatchTogetherModel
    @FocusState private var playFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 20) {
                Label(together.lobbyHeading ?? "", systemImage: "person.2")
                    .font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.green)
                HStack(spacing: 16) {
                    ForEach(Array(together.lobbyNames.enumerated()), id: \.offset) { _, name in
                        Text(name).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                            .padding(.horizontal, 24).frame(height: 56)
                            .background(Theme.control, in: .capsule)
                    }
                }
                Text("The lobby will stay open until someone presses play.")
                    .font(.system(size: 28)).foregroundStyle(Theme.synopsis)
            }
            .padding(32)
            .background(Theme.card, in: .rect(cornerRadius: 20))
            HStack(spacing: 24) {
                Button("Play Together") { Task { await together.playTogether() } }
                    .buttonStyle(TVButtonStyle(primary: true))
                    .focused($playFocused)
                Button("Leave") { Task { await together.leave() } }.buttonStyle(TVButtonStyle())
            }
            .focusSection()
        }
        // The actions this replaces had the focus, or the page just opened on the lobby.
        .onAppear { playFocused = true }
    }
}

/// Over every screen while no player is open: an open Watch Together this device is not in. It takes the
/// focus only when Up reaches it, on Join.
struct TogetherBanner: View {
    @Environment(AppModel.self) private var app
    let browser: Browser
    @FocusState private var joinFocused: Bool

    var body: some View {
        let banner = app.togetherBanner
        if browser.playing == nil, let text = banner.text {
            HStack(spacing: 28) {
                Image(systemName: "person.2.fill").font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Theme.amber)
                Text(text).font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.light).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Join") { Task { await join(banner) } }
                    .buttonStyle(TVButtonStyle(primary: true))
                    .focused($joinFocused)
                Button("Dismiss", action: banner.dismiss).buttonStyle(TVButtonStyle())
            }
            .padding(.vertical, 24)
            .background(Theme.amber.opacity(0.16))
            .background(Theme.ground)
            .focusSection()
            .defaultFocus($joinFocused, true, priority: .userInitiated)
        }
    }

    private func join(_ banner: WatchTogetherBanner) async {
        guard let client = app.client else { return }
        guard let joined = await banner.join(client) else {
            return app.live.say(banner.error ?? "Couldn't join Watch Together")
        }
        switch joined.kind {
        case .movie, .episode: browser.open(.item(joined.itemId))
        case .video: browser.open(.video(joined.itemId))
        }
    }
}

struct SyncChip: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "person.2")
            .font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.green)
            .padding(.horizontal, 22).padding(.vertical, 10)
            .background(Theme.green.opacity(0.18), in: .capsule)
    }
}

/// "Helga paused" or "Jason left", with the initial of the name it starts with.
struct MemberNotice: View {
    let text: String

    var body: some View {
        let name = text.prefix { $0 != " " }
        HStack(spacing: 24) {
            Text(name.prefix(1).uppercased()).font(.system(size: 44, weight: .bold)).foregroundStyle(.white)
                .frame(width: 84, height: 84).background(Theme.placeholder(name.count), in: .circle)
            Text(text).font(.system(size: 42, weight: .bold))
        }
        .padding(24)
        .background(Theme.card.opacity(0.96), in: .rect(cornerRadius: 28))
        .shadow(color: .black.opacity(0.6), radius: 40, y: 20)
        .accessibilityElement(children: .combine)
    }
}

/// Backing out of a player others still watch. Keep Watching has the focus first, and Menu does the same.
struct LeaveDialog: View {
    let text: String
    let keep: () -> Void
    let exits: PlayerExit
    @FocusState private var focus: String?

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 20) {
                Text("Leaving the player").font(.system(size: 40, weight: .bold))
                Text(text).font(.system(size: 30)).foregroundStyle(Theme.synopsis).multilineTextAlignment(.center)
                    .padding(.bottom, 12)
                option("Keep Watching", action: keep)
                option("Leave Watch Together", action: exits.leave)
                option("End for All", destructive: true, action: exits.endForAll)
            }
            .padding(48)
            .frame(width: 820)
            .background(Theme.card, in: .rect(cornerRadius: 28))
            .focusSection()
        }
        .defaultFocus($focus, "Keep Watching")
        .onAppear { focus = "Keep Watching" }
        .onExitCommand(perform: keep)
    }

    private func option(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { OptionText(text: title, destructive: destructive) }
            .buttonStyle(TVButtonStyle())
            .focused($focus, equals: title)
    }

    /// Red while unfocused; under focus, FocusLift's dark text reads on its light fill.
    private struct OptionText: View {
        @Environment(\.isFocused) private var focused
        let text: String
        let destructive: Bool

        var body: some View {
            let label = Text(text).frame(maxWidth: .infinity)
            if destructive && !focused { label.foregroundStyle(Theme.red) } else { label }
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
                Text("Waiting for everyone").font(.system(size: 40, weight: .bold))
                Text("Playback starts when everyone is ready.").font(.system(size: 28))
                    .foregroundStyle(Theme.synopsis).padding(.top, 8).padding(.bottom, 32)
                ForEach(Array(devices.enumerated()), id: \.offset) { _, device in
                    HStack(spacing: 20) {
                        LaunchMark(
                            spinning: device.status == .starting || device.status == .buffering,
                            done: device.status == .ready)
                        Text(WatchTogetherModel.waitName(device)).lineLimit(1)
                        Text(WatchTogetherModel.waitDetails(device.status)).foregroundStyle(Theme.secondary)
                            .layoutPriority(1)
                    }
                    .font(.system(size: 30))
                    .frame(height: 56)
                    .opacity(device.status == .notResponding ? 0.45 : 1)
                }
            }
            .padding(48)
            .frame(width: 820, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 28))
            .shadow(color: .black.opacity(0.6), radius: 40, y: 20)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
