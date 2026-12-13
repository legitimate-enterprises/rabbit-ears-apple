import RabbitEarsAPI
import SwiftUI

/// A More menu row's words and symbol, as every client names it.
public struct MenuEntryLabel: View {
    let entry: MenuEntry

    public init(_ entry: MenuEntry) { self.entry = entry }

    public var body: some View { Label(entry.title, systemImage: entry.symbol) }
}

/// For, the last section of a More menu: a heading that is never chosen, then its choices, the current one checked.
public struct ForSection: View {
    let menu: MenuFor
    let choose: (ForChoice) -> Void

    public init(_ menu: MenuFor, choose: @escaping (ForChoice) -> Void) {
        self.menu = menu
        self.choose = choose
    }

    public var body: some View {
        Section {
            // A menu draws a row that is not a control as a heading it never chooses.
            MenuEntryLabel(.audience(menu))
            ForEach(menu.choices, id: \.self) { choice in
                Toggle(choice.title, isOn: Binding(get: { choice == menu.checked }, set: { _ in choose(choice) }))
            }
        }
    }
}

extension CatalogModel {
    /// For on `item`: a movie's or show's own mark; a season's or episode's show's; By rating clears it.
    public func choose(_ choice: ForChoice, for item: Item) async {
        guard let holder = catalog.audienceHolder(of: item) else { return }
        await setAudience(choice.audience, for: holder)
    }

    /// The mark For checks for `item`: its holder's own, nil while its rating decides.
    public func forMark(of item: Item) -> Audience? {
        catalog.audienceHolder(of: catalog.item(item.id) ?? item)?.audience?.value1
    }
}
