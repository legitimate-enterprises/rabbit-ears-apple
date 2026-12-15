import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A new playlist, perhaps for an item or collection to land in, or a rename.
struct PlaylistNameRequest: Identifiable {
    let id = UUID()
    var kind = PlaylistKind.music
    var itemId: UID?
    /// The edition chosen on details; nil asks the server, which may ask the adult.
    var editionId: UID?
    var collectionId: UID?
    /// A library selection to add, in place of itemId.
    var itemIds: [UID] = []
    var renaming: Playlist?
}

struct PlaylistNameSheet: View {
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    let request: PlaylistNameRequest
    @State private var name = ""
    @State private var smart = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(request.renaming == nil ? "New playlist" : "Rename playlist").font(.system(size: 17, weight: .bold))
            LabeledField(label: "Name", error: playlists.error) {
                TextField("Name", text: $name).onSubmit(save)
            }
            if request.offersSmart { SmartToggle(isOn: $smart) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button(request.renaming == nil ? "Create" : "Save", action: save).buttonStyle(PrimaryButtonStyle())
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24).frame(width: 380)
        .background(Theme.card)
        .onAppear { name = request.renaming?.name ?? "" }
    }

    private func save() {
        if let rules = request.smartRules(named: name, smart: smart) {
            browser.smartNext = rules
            dismiss()
            return
        }
        Task {
            if let renaming = request.renaming {
                await playlists.rename(renaming, to: name)
            } else {
                guard let made = await playlists.create(name: name, kind: request.kind) else { return }
                if request.itemIds.isEmpty {
                    await playlists.add(
                        item: request.itemId, edition: request.editionId, collection: request.collectionId, to: made.id)
                } else {
                    await playlists.add(request.itemIds, to: made.id)
                }
            }
            if playlists.error == nil { dismiss() }
        }
    }
}
