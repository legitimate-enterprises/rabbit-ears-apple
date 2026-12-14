import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct SheetCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .padding(28)
            .frame(width: 400)
            .background(Theme.card)
    }
}

struct SheetButtons: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        HStack {
            Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle(fullWidth: true, height: 40))
                .keyboardShortcut(.cancelAction)
            Button(title, action: action).buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 40))
                .keyboardShortcut(.defaultAction).disabled(disabled)
        }
    }
}

/// The active adult's own PIN.
struct PinSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let member: Account
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var error: String?

    var body: some View {
        SheetCard {
            Text(member.hasPin ? "Change \(member.name)'s PIN" : "Set a PIN for \(member.name)")
                .font(.system(size: 20, weight: .bold))
            Text("Four digits, asked for when switching to \(member.name) on any device.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            LabeledField(label: "PIN") { SecureField("", text: $pin).accessibilityLabel("PIN") }
            LabeledField(label: "Confirm PIN", error: mismatch ? "PINs don't match." : nil) {
                SecureField("", text: $confirmation).accessibilityLabel("Confirm PIN").onSubmit { save(pin) }
            }
            if let error { Text(error).font(.system(size: 13)).foregroundStyle(Color(hex: 0xFF6B6B)) }
            if member.hasPin {
                Button("Remove PIN") { save(nil) }.buttonStyle(LinkButtonStyle())
            }
            SheetButtons(title: "Save", disabled: !valid) { save(pin) }
        }
    }

    private var mismatch: Bool { !confirmation.isEmpty && confirmation != pin }
    private var valid: Bool { pin.count == 4 && pin.allSatisfy { $0.isASCII && $0.isNumber } && pin == confirmation }

    private func save(_ pin: String?) {
        guard pin == nil || valid else { return }
        Task {
            do {
                try await app.setOwnPin(pin)
                dismiss()
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }
}
