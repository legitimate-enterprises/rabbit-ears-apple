import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Sign in, or Accept an invite reached from it.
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledField(label: "Server", error: note) {
                HStack(spacing: 0) {
                    Text(plain ? "http://" : "https://").foregroundStyle(plain ? Theme.red : Theme.secondary)
                    TextField("", text: $address.text, prompt: Text("media.example.com"))
                        .accessibilityLabel("Server").focused($focused).onSubmit(check)
                    mark
                }
            }
            if address.state == .checking {
                Text("Checking \(address.text)…").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            if case .failed(.notAnswering) = address.state {
                Button("Try again") { Task { await address.retry(with: model) } }.buttonStyle(LinkButtonStyle())
            }
        }
        .onChange(of: focused) { _, focused in if !focused { check() } }
        .task {
            if address.text.isEmpty { address.text = model.lastServer }
            await address.run(with: model)
        }
        // Only its buttons close it, each by changing what the check holds.
        .alert(
            "This connection isn't encrypted", isPresented: .constant(address.asking != nil),
            presenting: address.asking
        ) { _ in
            Button("Cancel", role: .cancel) { address.decline() }.keyboardShortcut(.defaultAction)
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
            ProgressView().controlSize(.small)
        } else if address.server != nil {
            Image(systemName: plain ? "lock.open.fill" : "lock.fill").foregroundStyle(plain ? Theme.red : Theme.green)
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
        AccountCard {
            Text("Sign in to \(model.serverName(at: address.server))").font(.system(size: 22, weight: .bold))
                .lineLimit(1)
            ServerField(address: address)
            LabeledField(label: "Email") {
                TextField("", text: $email).textContentType(.username).accessibilityLabel("Email")
            }
            LabeledField(label: "Password") {
                SecureField("", text: $password).textContentType(.password).accessibilityLabel("Password")
                    .onSubmit(submit)
            }
            if let error {
                Text(error.localizedDescription).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            Button(action: submit) {
                if busy { ProgressView().controlSize(.small) } else { Text("Sign in") }
            }
            .buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 44))
            .keyboardShortcut(.defaultAction)
            .disabled(busy || address.server == nil)
            Button("Have an invite code?", action: accept).buttonStyle(LinkButtonStyle())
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
        AccountCard(width: 440) {
            if error == .inviteInvalid {
                Text("This invite is no longer valid.").font(.system(size: 22, weight: .bold))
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
            Text("Join with an invite").font(.system(size: 22, weight: .bold))
            ServerField(address: address)
            LabeledField(label: "Invite code or link") {
                TextField("", text: $code, prompt: Text("XXXX-XXXX")).accessibilityLabel("Invite code")
                    .onSubmit(lookUp)
                    .onChange(of: code) { _, text in
                        if let link = JoinCode.parseLink(text) {
                            address.text = link.server.display
                            code = link.code
                        }
                    }
            }
            if let fieldError { Text(fieldError).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
            Button(action: lookUp) { Text("Continue") }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 44))
                .keyboardShortcut(.defaultAction).disabled(busy)
            Button("Sign in instead", action: back).buttonStyle(LinkButtonStyle())
        }
    }

    private func form(_ preview: Components.Schemas.JoinPreview) -> some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(preview.invitedBy ?? "Someone") invited you to \(model.serverName(at: address.server))").font(
                    .system(size: 22, weight: .bold)
                ).lineLimit(1)
                Text("Create your account to join.").foregroundStyle(Theme.secondary)
            }
            LabeledField(label: "Server") { TextField("", text: .constant(address.text)).disabled(true).opacity(0.6) }
            LabeledField(label: "Name") { TextField("", text: $name).accessibilityLabel("Name") }
            LabeledField(label: "Password", error: checked.passwordError) {
                SecureField("", text: $password).textContentType(.newPassword).accessibilityLabel("Password")
            }
            LabeledField(label: "Confirm password", error: checked.confirmationError) {
                SecureField("", text: $confirmation).textContentType(.newPassword).accessibilityLabel(
                    "Confirm password"
                ).onSubmit(create)
            }
            if let fieldError { Text(fieldError).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
            Button(action: create) { Text("Create account") }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 44))
                .keyboardShortcut(.defaultAction)
                .disabled(!canCreate)
            Text("This device will show your household.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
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
    @FocusState private var focused: Account.ID?

    var body: some View {
        picker.sheet(item: $pinFor) { PinDialog(profile: $0) }
            .onAppear { pinFor = model.pinPrompt }
    }

    private var picker: some View {
        VStack(spacing: 40) {
            Text("Who's watching?").font(.system(size: 32, weight: .bold))
            Flow(spacing: 40) {
                ForEach(model.profiles) { profile in
                    Button {
                        if profile.hasPin { pinFor = profile } else { choose(profile) }
                    } label: {
                        VStack(spacing: 12) {
                            Avatar(account: profile, size: 120)
                                .overlay(alignment: .bottomTrailing) {
                                    if profile.hasPin {
                                        Circle().fill(Theme.ground).frame(width: 30, height: 30)
                                            .overlay(Image(systemName: "lock.fill").foregroundStyle(Theme.amber))
                                            .offset(x: 2, y: 2).accessibilityLabel("PIN required")
                                    }
                                }
                                .overlay(
                                    Circle().stroke(Theme.amber, lineWidth: focused == profile.id ? 3 : 0).padding(-3))
                            Text(profile.name).font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .focused($focused, equals: profile.id)
                    .accessibilityLabel(profile.hasPin ? "\(profile.name), PIN required" : profile.name)
                }
            }
            if let error { Text(error).font(.system(size: 13)).foregroundStyle(Color(hex: 0xFF6B6B)) }
            HStack(spacing: 6) {
                Text("This Mac is in \(model.householdName ?? "your")'s household.").foregroundStyle(Theme.secondary)
                Button("Not you? Sign in as someone else") { Task { await model.signOut() } }
                    .buttonStyle(LinkButtonStyle())
            }
            .font(.system(size: 13))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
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

struct ChangePasswordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var error: AppError?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Change password").font(.system(size: 20, weight: .bold))
            LabeledField(label: "Current password") {
                SecureField("", text: $current).textContentType(.password).accessibilityLabel("Current password")
            }
            LabeledField(label: "New password", error: checked.passwordError) {
                SecureField("", text: $new).textContentType(.newPassword).accessibilityLabel("New password")
            }
            LabeledField(label: "Confirm new password", error: checked.confirmationError) {
                SecureField("", text: $confirmation).textContentType(.newPassword).accessibilityLabel(
                    "Confirm new password"
                ).onSubmit(save)
            }
            if let error { Text(error.localizedDescription).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle(fullWidth: true, height: 40))
                    .keyboardShortcut(.cancelAction)
                Button(action: save) { Text("Save") }.buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 40))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(28)
        .frame(width: 360)
        .background(Theme.card)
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
