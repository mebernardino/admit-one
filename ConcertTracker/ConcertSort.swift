import Foundation

/// The orders the concert list can be shown in. Sections stay the same; only
/// the order of artists inside each section changes.
enum ConcertSort: String, CaseIterable, Identifiable {
    case bestMatch
    case soonest
    case cheapest
    case artistAZ

    static let storageKey = "concertSort"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bestMatch: "Best Match"
        case .soonest: "Soonest"
        case .cheapest: "Cheapest"
        case .artistAZ: "Artist A–Z"
        }
    }

    /// One line saying what decides the order, shown under each option in the sort menu.
    var explanation: String {
        switch self {
        case .bestMatch: "Artists you listen to most on Spotify first"
        case .soonest: "Nearest date first"
        case .cheapest: "Lowest listed price first"
        case .artistAZ: "Alphabetical by artist"
        }
    }

    /// Groups arrive in best-match order, so that sort keeps them as they are.
    /// Ties keep that order too, since Swift's sort is stable.
    func apply(to groups: [ConcertGroup]) -> [ConcertGroup] {
        switch self {
        case .bestMatch:
            groups
        case .soonest:
            groups.sorted { $0.first.sortKey < $1.first.sortKey }
        case .cheapest:
            // Shows without a listed price go last, soonest first among themselves.
            groups.sorted { a, b in
                switch (a.priceRange?.min, b.priceRange?.min) {
                case let (priceA?, priceB?) where priceA != priceB: priceA < priceB
                case (.some, nil): true
                case (nil, .some): false
                default: a.first.sortKey < b.first.sortKey
                }
            }
        case .artistAZ:
            groups.sorted { $0.artistName.localizedCaseInsensitiveCompare($1.artistName) == .orderedAscending }
        }
    }
}
