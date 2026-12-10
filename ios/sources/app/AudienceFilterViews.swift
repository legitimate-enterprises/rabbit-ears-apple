import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The For level: Anyone, then each audience, the picked one checked.
struct AudienceList: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: Audience?

    var body: some View {
        List(ListFor.options, id: \.self) { audience in
            Button {
                selection = audience
                dismiss()
            } label: {
                HStack {
                    Text(ListFor.name(audience)).foregroundStyle(Theme.primary)
                    Spacer()
                    if selection == audience { Image(systemName: "checkmark").foregroundStyle(Theme.amber) }
                }
                .contentShape(.rect)
            }
            .accessibilityAddTraits(selection == audience ? .isSelected : [])
        }
        .navigationTitle(ListFor.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The For tag of the inline filters: `For`, or `For: Kids` checked, opening Anyone and each audience.
struct AudienceTag: View {
    @Environment(AppModel.self) private var app
    let spec: ListSpec

    var body: some View {
        if app.offersAudience(spec.list) {
            let filters = app.filtersBinding(spec.list)
            Menu {
                Picker(ListFor.title, selection: filters.audience) {
                    ForEach(ListFor.options, id: \.self) { Text(ListFor.name($0)) }
                }
                .pickerStyle(.inline)
            } label: {
                CheckTag(on: filters.wrappedValue.audience != nil) {
                    Text(ListFor.label(filters.wrappedValue.audience))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                }
            }
            .buttonStyle(.plain)
        }
    }
}
