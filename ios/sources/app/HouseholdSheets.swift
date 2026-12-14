import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The confirming button in a sheet's navigation bar.
struct SheetAction {
    let title: String
    let disabled: Bool
    let run: () -> Void
}

struct SheetPage<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let action: SheetAction?
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) { content }.padding(16)
            }
            .background(Theme.ground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let action {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action.title, action: action.run).disabled(action.disabled)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }
}

/// The active adult's own PIN, pushed from Preferences' Account page; a
/// save or removal goes back to it.
struct PinPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let member: Account
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Four digits, asked for when switching to \(member.name) on any device.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                LabeledField(label: "PIN") {
                    SecureField("", text: $pin).keyboardType(.numberPad).accessibilityLabel("PIN")
                }
                LabeledField(label: "Confirm PIN", error: mismatch ? "PINs don't match." : nil) {
                    SecureField("", text: $confirmation).keyboardType(.numberPad).accessibilityLabel("Confirm PIN")
                }
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error) }
                if member.hasPin { Button("Remove PIN") { save(nil) }.buttonStyle(LinkButtonStyle()) }
            }
            .padding(16)
        }
        .background(Theme.ground)
        .navigationTitle(member.hasPin ? "Change \(member.name)'s PIN" : "Set a PIN for \(member.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save(pin) }.disabled(!valid) }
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

/// One choice of several, only one of which is picked.
struct RadioRow<Leading: View>: View {
    let title: String
    var detail: String?
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                leading
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.primary)
                    if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
                }
                Spacer()
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").font(.system(size: 22))
                    .foregroundStyle(selected ? Theme.amber : Theme.secondary)
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
