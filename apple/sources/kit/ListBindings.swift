import RabbitEarsAPI
import SwiftUI

extension AppModel {
    /// The active profile's sort of `list`, for a picker; setting it remembers it.
    public func sortBinding(_ list: LibraryList) -> Binding<LibrarySort> {
        Binding(get: { self.sort(list) }, set: { self.setSort($0, for: list) })
    }

    /// The active profile's filters of `list`, for the controls that change them.
    public func filtersBinding(_ list: LibraryList) -> Binding<ListFilters> {
        Binding(get: { self.filters(list) }, set: { self.setFilters($0, for: list) })
    }
}

extension Binding<ListFilters> {
    /// Whether `filter` is on, for its check tag or menu toggle.
    public func isOn(_ filter: ListFilter) -> Binding<Bool> {
        Binding<Bool>(
            get: { wrappedValue.on.contains(filter) },
            set: { on in
                if on { wrappedValue.on.insert(filter) } else { wrappedValue.on.remove(filter) }
            })
    }

    /// The genre or channel picked, for its menu.
    public var pick: Binding<UID?> {
        Binding<UID?>(get: { wrappedValue.pick }, set: { wrappedValue.pick = $0 })
    }
}
