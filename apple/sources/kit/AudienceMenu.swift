import RabbitEarsAPI
import SwiftUI

/// The last row of a More menu, as Download is a row: who a movie, show or channel is for, opening Adults,
/// Everyone and Kids with the current one checked, and Use rating while `clear` is given.
public struct AudienceMenu: View {
    let current: Audience
    let choose: (Audience) -> Void
    let clear: (() -> Void)?

    public init(_ current: Audience, choose: @escaping (Audience) -> Void, clear: (() -> Void)? = nil) {
        self.current = current
        self.choose = choose
        self.clear = clear
    }

    public var body: some View {
        Menu {
            Picker(ListFor.title, selection: Binding(get: { current }, set: choose)) {
                ForEach(Audience.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline).labelsHidden()
            if let clear {
                Divider()
                Button("Use rating", action: clear)
            }
        } label: {
            Label(ListFor.label(current), systemImage: "person.3")
        }
    }
}

/// `AudienceMenu` for a title: a movie's or show's own mark, or a season's or episode's show's.
public struct TitleAudienceMenu: View {
    @Environment(CatalogModel.self) private var model
    let item: Item

    public init(item: Item) { self.item = item }

    public var body: some View {
        if let holder = model.catalog.audienceHolder(of: item) {
            AudienceMenu(
                holder.shownFor, choose: { audience in Task { await model.setAudience(audience, for: holder) } },
                clear: holder.audience == nil ? nil : { Task { await model.setAudience(nil, for: holder) } })
        }
    }
}
