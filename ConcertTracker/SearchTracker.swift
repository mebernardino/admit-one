import Foundation

/// Keeps track of the concert searches on the main screen, so that only the newest one
/// puts its results on screen and the list is never shown under filters it wasn't found with.
struct SearchTracker {
    /// One search, started with a set of filters.
    struct Search {
        fileprivate let number: Int
        let preferences: SearchPreferences
        /// A refresh with the same filters keeps the current list up while it searches;
        /// new filters show the loading screen, since the list on screen no longer fits them.
        let keepsListOnScreen: Bool
    }

    private var latestNumber = 0
    /// The filters the list on screen was found with, if any list is on screen.
    private(set) var shownPreferences: SearchPreferences?

    mutating func start(with preferences: SearchPreferences) -> Search {
        latestNumber += 1
        return Search(number: latestNumber, preferences: preferences, keepsListOnScreen: shownPreferences == preferences)
    }

    /// Whether `search` is still the newest. An older one finishing late, such as a refresh
    /// started before the filters changed, must not replace what the newer one shows.
    func isCurrent(_ search: Search) -> Bool {
        search.number == latestNumber
    }

    /// Records that `search`'s results are now on screen.
    mutating func show(_ search: Search) {
        shownPreferences = search.preferences
    }

    /// Records that no list is on screen, such as after an error.
    mutating func clear() {
        shownPreferences = nil
    }
}
