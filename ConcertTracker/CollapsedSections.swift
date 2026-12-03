import Foundation
import Observation

/// Which sections of a list the user folded shut, kept between launches so a section
/// they don't care about stays out of the way.
@Observable
final class CollapsedSections {
    private let key: String
    private let defaults: UserDefaults
    private(set) var ids: Set<String>

    /// `key` names the list, so each screen remembers its own sections.
    init(key: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
        ids = Set(defaults.stringArray(forKey: key) ?? [])
    }

    func isCollapsed(_ id: String) -> Bool {
        ids.contains(id)
    }

    func toggle(_ id: String) {
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        save()
    }

    func expand(_ id: String) {
        guard ids.remove(id) != nil else { return }
        save()
    }

    private func save() {
        defaults.set(ids.sorted(), forKey: key)
    }
}
