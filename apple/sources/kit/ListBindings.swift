import RabbitEarsAPI
import SwiftUI

extension AppModel {
    /// The active profile's sort of `list`, for a picker; setting another remembers it in its default
    /// direction, and setting the current one keeps its direction.
    public func sortBinding(_ list: LibraryList) -> Binding<LibrarySort> {
        Binding(get: { self.sort(list) }, set: { if $0 != self.sort(list) { self.setSort($0, for: list) } })
    }

    /// Whether the active profile's sort of `list` runs backwards, for a Reverse order toggle.
    public func reversedBinding(_ list: LibraryList) -> Binding<Bool> {
        Binding(get: { self.reversed(list) }, set: { self.setReversed($0, for: list) })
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

    /// The audience picked, for the For menu.
    public var audience: Binding<Audience?> {
        Binding<Audience?>(get: { wrappedValue.audience }, set: { wrappedValue.audience = $0 })
    }
}
