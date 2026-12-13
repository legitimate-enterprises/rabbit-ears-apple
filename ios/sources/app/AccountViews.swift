import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct SignInFlow: View {
    @State private var accepting = false
    @State private var address = ServerCheck()

    var body: some View {
        if accepting {
            AcceptView(address: address, back: { accepting = false })
        } else {
            SignInView(address: address, accept: { accepting = true })
        }
    }
}

/// The Server field: a host behind a fixed prefix, checked when the field
/// is left, and the warning a server that answers only plain http waits on.
struct ServerField: View {
    @Environment(AppModel.self) private var model
    @Bindable var address: ServerCheck
    @FocusState private var focused: Bool
    @State private var discovery = ServerDiscovery()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledField(label: "Server", error: note) {
                HStack(spacing: 0) {
                    Text(plain ? "http://" : "https://").foregroundStyle(plain ? Theme.error : Theme.secondary)
                    TextField("", text: $address.text, prompt: Text("media.example.com"))
                        .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().accessibilityLabel("Server")
                        .focused($focused).submitLabel(.next).onSubmit(check)
                    mark
                }
            }
            if address.state == .checking {
                Text("Checking \(address.text)…").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            if case .failed(.notAnswering) = address.state {
                Button("Try again") { Task { await address.retry(with: model) } }.buttonStyle(LinkButtonStyle())
            }
            if address.server == nil, !discovery.servers.isEmpty {
                Text("On this network").font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.top, 4)
                ForEach(discovery.servers, id: \.self) { server in
                    Button("\(server.name) · \(server.endpoint.display)") {
                        address.text = server.endpoint.display
                        check()
                    }
                    .buttonStyle(LinkButtonStyle())
                }
            }
        }
        .onChange(of: focused) { _, focused in if !focused { check() } }
        .onAppear { discovery.start() }
        .onDisappear { discovery.stop() }
        .task {
            if address.text.isEmpty { address.text = model.lastServer }
            await address.run(with: model)
        }
        // Only its buttons close it, each by changing what the check holds.
        .alert(
            "This connection isn't encrypted", isPresented: .constant(address.asking != nil),
            presenting: address.asking
        ) { _ in
            Button("Cancel", role: .cancel) { address.decline() }
            Button("Connect without encryption") { address.connectUnencrypted(with: model) }
        } message: { server in
            Text(
                "\(model.serverName(at: server)) at \(server.display) answers only over plain HTTP. "
                    + "Anyone on this network could read your password and see what you watch.")
        }
    }

    private var plain: Bool { address.server?.encrypted == false }

    private var note: String? {
        switch address.state {
        case .failed(let error): error.localizedDescription
        case .found where plain: "Not encrypted. Use it only on a network you trust."
        default: nil
        }
    }

    @ViewBuilder private var mark: some View {
        if address.state == .checking {
            ProgressView()
        } else if address.server != nil {
            Image(systemName: plain ? "lock.open.fill" : "lock.fill")
                .foregroundStyle(plain ? Theme.error : Theme.green)
                .accessibilityLabel(plain ? "Not encrypted" : "Encrypted")
        }
    }

    private func check() { Task { await address.run(with: model) } }
}

struct SignInView: View {
    @Environment(AppModel.self) private var model
    let address: ServerCheck
    let accept: () -> Void
    @State private var email = ""
    @State private var password = ""
    @State private var error: AppError?
    @State private var busy = false

    var body: some View {
        AccountPage(name: model.serverName(at: address.server), encrypted: address.server?.encrypted != false) {
            Text("Sign in to \(model.serverName(at: address.server))").font(.system(size: 26, weight: .bold))
                .lineLimit(1)
            ServerField(address: address)
            LabeledField(label: "Email") {
                TextField("", text: $email).keyboardType(.emailAddress).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("Email")
            }
            LabeledField(label: "Password") {
                SecureField("", text: $password).textContentType(.password).accessibilityLabel("Password")
                    .submitLabel(.go).onSubmit(submit)
            }
            if let error {
                Text(error.localizedDescription).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            Button(action: submit) {
                if busy { ProgressView().tint(Theme.ground) } else { Text("Sign in") }
            }
            .buttonStyle(PrimaryButtonStyle(fullWidth: true))
            .disabled(busy || address.server == nil)
            Button("Have an invite code?", action: accept).buttonStyle(LinkButtonStyle())
                .frame(maxWidth: .infinity)
        }
    }

    private func submit() {
        guard !busy, let server = address.server else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.signIn(server: server.display, email: email, password: password)
            } catch {
                self.error = error as? AppError ?? .server(error.localizedDescription)
            }
        }
    }
}

struct AcceptView: View {
    @Environment(AppModel.self) private var model
    let address: ServerCheck
    let back: () -> Void
    @State private var code = ""
    @State private var preview: Components.Schemas.JoinPreview?
    @State private var name = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: AppError?
    @State private var busy = false

    var body: some View {
        AccountPage(name: model.serverName(at: address.server), encrypted: address.server?.encrypted != false) {
            if error == .inviteInvalid {
                Text("This invite is no longer valid.").font(.system(size: 26, weight: .bold))
                Text("Ask the person who invited you for a new one.").foregroundStyle(Theme.secondary)
                Button("Sign in", action: back).buttonStyle(LinkButtonStyle())
            } else if let preview {
                form(preview)
            } else {
                codeStep
            }
        }
    }

    private var codeStep: some View {
        Group {
            Text("Join with an invite").font(.system(size: 26, weight: .bold))
            ServerField(address: address)
            LabeledField(label: "Invite code or link") {
                TextField("", text: $code, prompt: Text("XXXX-XXXX")).textInputAutocapitalization(.characters)
                    .autocorrectionDisabled().accessibilityLabel("Invite code")
                    .submitLabel(.continue).onSubmit(lookUp)
                    .onChange(of: code) { _, text in
                        if let link = JoinCode.parseLink(text) {
                            address.text = link.server.display
                            code = link.code
                        }
                    }
            }
            if let fieldError { Text(fieldError).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
            Button(action: lookUp) { Text("Continue") }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true)).disabled(busy)
            Button("Sign in instead", action: back).buttonStyle(LinkButtonStyle()).frame(maxWidth: .infinity)
        }
    }

    private func form(_ preview: Components.Schemas.JoinPreview) -> some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(preview.invitedBy ?? "Someone") invited you to \(model.serverName(at: address.server))")
                    .font(.system(size: 26, weight: .bold)).lineLimit(1)
                Text("Create your account to join.").font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            LabeledField(label: "Server") { TextField("", text: .constant(address.text)).disabled(true).opacity(0.6) }
            LabeledField(label: "Name") { TextField("", text: $name).textContentType(.name).accessibilityLabel("Name") }
            LabeledField(label: "Password", error: checked.passwordError) {
                SecureField("", text: $password).textContentType(.newPassword).accessibilityLabel("Password")
            }
            LabeledField(label: "Confirm password", error: checked.confirmationError) {
                SecureField("", text: $confirmation).textContentType(.newPassword)
                    .accessibilityLabel("Confirm password").onSubmit(create)
            }
            if let fieldError { Text(fieldError).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
            Button(action: create) { Text("Create account") }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                .disabled(!canCreate)
            Text("This device will show your household.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private var fieldError: String? { error.map { $0.localizedDescription } }
    private var checked: NewPassword { NewPassword(password, confirmation: confirmation) }
    private var canCreate: Bool { !busy && checked.isValid }

    private func lookUp() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            await address.run(with: model)
            guard let server = address.server else { return }
            do {
                let found = try await model.joinPreview(server: server.display, code: code)
                name = found.name
                error = nil
                preview = found
            } catch {
                self.error = error as? AppError ?? .server(error.localizedDescription)
            }
        }
    }

    private func create() {
        guard canCreate else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.acceptJoin(server: address.text, code: code, name: name, password: password)
            } catch {
                self.error = error as? AppError ?? .server(error.localizedDescription)
            }
        }
    }
}

struct WhosWatchingView: View {
    @Environment(AppModel.self) private var model
    @State private var pinFor: Account?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                Text("Who's watching?").font(.system(size: 26, weight: .bold))
                LazyVGrid(columns: [GridItem(.fixed(130), spacing: 36), GridItem(.fixed(130))], spacing: 28) {
                    ForEach(model.profiles) { profile in
                        Button {
                            if profile.hasPin { pinFor = profile } else { choose(profile) }
                        } label: {
                            VStack(spacing: 12) {
                                Avatar(account: profile, size: 112)
                                    .overlay(alignment: .bottomTrailing) {
                                        if profile.hasPin {
                                            Circle().fill(Theme.ground).frame(width: 30, height: 30)
                                                .overlay(Image(systemName: "lock.fill").foregroundStyle(Theme.amber))
                                                .offset(x: 2, y: 2)
                                        }
                                    }
                                Text(profile.name).font(.system(size: 15, weight: .semibold))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(profile.hasPin ? "\(profile.name), PIN required" : profile.name)
                    }
                }
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error) }
                VStack(spacing: 10) {
                    Text("This \(UIDevice.current.model) is in \(model.householdName ?? "your")'s household.")
                        .foregroundStyle(Theme.secondary)
                    Button("Not you? Sign in as someone else") { Task { await model.signOut() } }
                        .buttonStyle(LinkButtonStyle())
                }
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .background(Theme.ground)
        .overlay {
            if let profile = pinFor {
                PinDialog(profile: profile) { pinFor = nil }
            }
        }
        .onAppear { pinFor = model.pinPrompt }
    }

    /// The server has the last word: a PIN set since this list loaded asks for it.
    private func choose(_ profile: Account) {
        Task {
            do {
                try await model.choose(profile)
            } catch AppError.pinRequired {
                pinFor = profile
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Pushed from Preferences' Account page; a change saved goes back to it.
struct ChangePasswordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var error: AppError?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LabeledField(label: "Current password") {
                    SecureField("", text: $current).textContentType(.password)
                        .accessibilityLabel("Current password")
                }
                LabeledField(label: "New password", error: checked.passwordError) {
                    SecureField("", text: $new).textContentType(.newPassword).accessibilityLabel("New password")
                }
                LabeledField(label: "Confirm new password", error: checked.confirmationError) {
                    SecureField("", text: $confirmation).textContentType(.newPassword)
                        .accessibilityLabel("Confirm new password").onSubmit(save)
                }
                if let error {
                    Text(error.localizedDescription).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }
            .padding(16)
        }
        .background(Theme.ground)
        .navigationTitle("Change password")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(!canSave)
            }
        }
    }

    private var checked: NewPassword { NewPassword(new, confirmation: confirmation) }
    private var canSave: Bool { !busy && !current.isEmpty && checked.isValid }

    private func save() {
        guard canSave else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.changePassword(current: current, new: new)
                dismiss()
            } catch {
                self.error = error as? AppError ?? .server(error.localizedDescription)
            }
        }
    }
}
