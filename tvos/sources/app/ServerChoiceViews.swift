import RabbitEarsKit
import SwiftUI

struct ChooseServerView: View {
    @Environment(AppModel.self) private var model
    let chosen: (ServerEndpoint, Bool) -> Void
    @State private var discovery = ServerDiscovery()
    @State private var address = ServerCheck()
    @State private var typing = false
    /// Whether the address being checked was picked from the servers found.
    @State private var found = false
    /// Where each server found is reached, once checked: its public
    /// address when that answers, so the row shows what picking it signs in at.
    @State private var reached: [FoundServer: ServerEndpoint] = [:]
    @FocusState private var focus: Focus?
    private enum Focus { case field, retry, change }

    var body: some View {
        Group {
            if let server = address.asking {
                UnencryptedView(server: server, back: address.decline) {
                    address.connectUnencrypted(with: model)
                    chosen(server, found)
                }
            } else {
                chooser
            }
        }
        .onAppear { if address.text.isEmpty { address.text = model.lastServer } }
        .task { discovery.start() }
        .task(id: discovery.servers) {
            for server in discovery.servers where reached[server] == nil {
                reached[server] = (try? await model.check(server.endpoint.display)) ?? server.endpoint
            }
        }
        .onDisappear { discovery.stop() }
    }

    private var chooser: some View {
        AccountPage(name: AppModel.productName) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Choose your server").font(.system(size: 80, weight: .bold))
                Text(subtitle).font(.system(size: 30)).foregroundStyle(Theme.secondary).padding(.top, 20)
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(discovery.servers, id: \.self) { server in
                        Button {
                            address.text = (reached[server] ?? server.endpoint).display
                            check(found: true)
                        } label: {
                            ServerRow(
                                name: server.name, endpoint: reached[server] ?? server.endpoint,
                                checked: reached[server] != nil)
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                    if typing {
                        // The system keyboard shows only what is typed, so the prefix stays on the row.
                        HStack(spacing: 12) {
                            Text("https://").font(.system(size: 32)).foregroundStyle(Theme.secondary)
                            TextField("Server address", text: $address.text, prompt: Text("media.example.com"))
                                .accessibilityLabel("Server address")
                                .textContentType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                                .focused($focus, equals: .field).onSubmit { check(found: false) }
                                .font(.system(size: 32))
                        }
                    }
                    status
                }
                .frame(width: 948, alignment: .leading)
                .padding(.top, 44)
                HStack(spacing: 28) {
                    if case .failed = address.state {
                        if address.retryable {
                            Button("Try again") { check(found: found) }.focused($focus, equals: .retry)
                        }
                        Button("Change the address", action: enterAddress).focused($focus, equals: .change)
                    } else if !typing {
                        Button("Enter an address", action: enterAddress)
                    }
                    Button("Search again") { discovery.restart() }
                }
                .buttonStyle(TVButtonStyle())
                .padding(.top, 44)
            }
            .padding(.leading, 120).padding(.top, 120)
        }
    }

    @ViewBuilder private var status: some View {
        switch address.state {
        case .checking:
            HStack(spacing: 16) {
                ProgressView()
                Text("Checking \(address.text)…").font(.system(size: 28)).foregroundStyle(Theme.synopsis)
            }
        case .failed(let error):
            Text(error.localizedDescription).font(.system(size: 28)).foregroundStyle(Theme.red)
        default:
            if typing {
                Text("A nearby iPhone offers its keyboard.").font(.system(size: 28)).foregroundStyle(Theme.synopsis)
            }
        }
    }

    private var subtitle: String {
        if !discovery.servers.isEmpty { return "Rabbit Ears servers found on this network." }
        if discovery.available == false {
            return "This Apple TV can't search the network. Enter your server's address."
        }
        return "Searching this network for Rabbit Ears servers."
    }

    private func enterAddress() {
        typing = true
        focus = .field
    }

    /// Checks the address typed or picked, and moves on once its server is
    /// found; one that answers only plain http shows its warning first. A
    /// failure takes the focus to the first action it offers.
    private func check(found: Bool) {
        guard address.state != .checking else { return }
        self.found = found
        Task {
            await address.retry(with: model)
            if let server = address.server { chosen(server, found) }
            if case .failed = address.state { focus = address.retryable ? .retry : .change }
        }
    }
}

struct ServerRow: View {
    let name: String
    let endpoint: ServerEndpoint
    /// Until the check says how the server is reached, the row claims neither.
    var checked = true

    var body: some View {
        HStack(spacing: 34) {
            RabbitEarsMark().stroke(Theme.amber, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .frame(width: 40, height: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 36, weight: .bold))
                HStack(spacing: 16) {
                    Text("\(endpoint.display) · on this network").font(.system(size: 28)).foregroundStyle(.secondary)
                    if checked && !endpoint.encrypted { NotEncryptedTag() }
                }
            }
            Spacer(minLength: 0)
            if checked && endpoint.encrypted {
                Image(systemName: "lock.fill").font(.system(size: 30)).foregroundStyle(Theme.green)
                    .accessibilityLabel("Encrypted")
            }
        }
        .padding(.horizontal, 34)
        .frame(width: 948, height: 126)
        .background(Theme.control, in: .rect(cornerRadius: 20))
    }
}

/// The warning a server that answers only plain http waits behind. Go back
/// takes the focus first.
struct UnencryptedView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEndpoint
    let back: () -> Void
    let connect: () -> Void

    var body: some View {
        AccountPage(name: model.serverName(at: server), encrypted: server.encrypted) {
            VStack(alignment: .leading, spacing: 0) {
                Text("This connection isn't encrypted").font(.system(size: 80, weight: .bold))
                Text(
                    "\(model.serverName(at: server)) at \(server.display) answers only over plain HTTP. "
                        + "Anyone on this network could read your password and see what you watch."
                )
                .font(.system(size: 34)).foregroundStyle(Theme.synopsis).frame(width: 1200, alignment: .leading)
                .padding(.top, 20)
                HStack(spacing: 28) {
                    Button("Go back", action: back)
                    Button("Connect without encryption", action: connect)
                }
                .buttonStyle(TVButtonStyle())
                .padding(.top, 44)
            }
            .padding(.leading, 120).padding(.top, 120)
        }
        .onExitCommand(perform: back)
    }
}
