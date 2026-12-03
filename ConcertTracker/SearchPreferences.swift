import Foundation
import Observation

/// A US state (or DC) that concerts can be searched in.
struct USState: Identifiable, Hashable {
    let code: String
    let name: String

    var id: String { code }

    static let all: [USState] = [
        ("AL", "Alabama"), ("AK", "Alaska"), ("AZ", "Arizona"), ("AR", "Arkansas"), ("CA", "California"),
        ("CO", "Colorado"), ("CT", "Connecticut"), ("DE", "Delaware"), ("DC", "District of Columbia"),
        ("FL", "Florida"), ("GA", "Georgia"), ("HI", "Hawaii"), ("ID", "Idaho"), ("IL", "Illinois"),
        ("IN", "Indiana"), ("IA", "Iowa"), ("KS", "Kansas"), ("KY", "Kentucky"), ("LA", "Louisiana"),
        ("ME", "Maine"), ("MD", "Maryland"), ("MA", "Massachusetts"), ("MI", "Michigan"), ("MN", "Minnesota"),
        ("MS", "Mississippi"), ("MO", "Missouri"), ("MT", "Montana"), ("NE", "Nebraska"), ("NV", "Nevada"),
        ("NH", "New Hampshire"), ("NJ", "New Jersey"), ("NM", "New Mexico"), ("NY", "New York"),
        ("NC", "North Carolina"), ("ND", "North Dakota"), ("OH", "Ohio"), ("OK", "Oklahoma"), ("OR", "Oregon"),
        ("PA", "Pennsylvania"), ("RI", "Rhode Island"), ("SC", "South Carolina"), ("SD", "South Dakota"),
        ("TN", "Tennessee"), ("TX", "Texas"), ("UT", "Utah"), ("VT", "Vermont"), ("VA", "Virginia"),
        ("WA", "Washington"), ("WV", "West Virginia"), ("WI", "Wisconsin"), ("WY", "Wyoming"),
    ].map { USState(code: $0.0, name: $0.1) }

    static func named(_ code: String) -> String {
        all.first { $0.code == code }?.name ?? code
    }

    /// Selects a state that wasn't selected, or deselects one that was; keeps codes sorted.
    static func toggling(_ code: String, in selectedCodes: [String]) -> [String] {
        selectedCodes.contains(code) ? selectedCodes.filter { $0 != code } : (selectedCodes + [code]).sorted()
    }
}

/// The filters the user picks for concert searches.
struct SearchPreferences: Codable, Equatable {
    static let maxPriceSliderRange = 20...500
    static let maxPriceLimit = 1...5000
    /// Countries Ticketmaster lists concerts in.
    static let searchableCountryCodes = [
        "AT", "AU", "BE", "BR", "CA", "CH", "CZ", "DE", "DK", "ES", "FI",
        "FR", "GB", "IE", "IT", "MX", "NL", "NO", "NZ", "PL", "SE", "US",
    ]

    enum SearchArea: String, Codable, CaseIterable {
        /// A whole country, or chosen US states.
        case region
        /// Within a distance of a ZIP code, city, or address.
        case nearPlace
    }

    /// The slider covers typical trips; any distance in `radiusLimit` can be typed in.
    static let radiusSliderRange = 5...250
    static let radiusLimit = 1...500

    var searchArea: SearchArea
    /// Two-letter country code, like "US" or "GB".
    var countryCode: String
    /// Two-letter codes of the US states to search, in alphabetical order.
    /// Only used when the country is the US; other countries are searched whole.
    var stateCodes: [String]
    /// The place to search around, when searching near a place.
    var place: SearchPlace?
    var radiusMiles: Int
    /// The most the user wants to pay for the cheapest ticket; nil means no limit.
    var maxPrice: Int?
    var includeUnlistedPrices: Bool
    var startDate: Date
    var endDate: Date

    /// The US is searched by state; every other country as a whole.
    var searchesByState: Bool { countryCode == "US" }

    /// Ready to search: a found place, a country other than the US, or at least one US state.
    var hasSearchArea: Bool {
        switch searchArea {
        case .nearPlace: place != nil
        case .region: !searchesByState || !stateCodes.isEmpty
        }
    }

    /// "Within 25 mi of Champaign, IL", "Illinois", "Illinois & Indiana",
    /// "IL, IN, WI" for longer lists, or a country name.
    var areaSummary: String {
        if searchArea == .nearPlace {
            return place.map { "Within \(radiusMiles) mi of \($0.name)" } ?? "No place chosen"
        }
        guard searchesByState else { return Self.countryName(countryCode) }
        switch stateCodes.count {
        case 0: return "No states chosen"
        case 1: return USState.named(stateCodes[0])
        case 2: return "\(USState.named(stateCodes[0])) & \(USState.named(stateCodes[1]))"
        default: return stateCodes.joined(separator: ", ")
        }
    }

    static func countryName(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forRegionCode: code) ?? code
    }

    /// Reads a number the user typed (ignoring anything that isn't a digit, like "$"),
    /// keeping it within `limits`. Returns nil if there's no number.
    static func wholeNumber(fromTypedText text: String, within limits: ClosedRange<Int>) -> Int? {
        guard let number = Int(text.filter(\.isNumber).prefix(6)) else { return nil }
        return min(max(number, limits.lowerBound), limits.upperBound)
    }

    /// The US with no states chosen; the user picks an area during setup.
    /// 25 miles around a city takes in its suburbs.
    static func makeDefault(now: Date = .now, calendar: Calendar = .current) -> SearchPreferences {
        let today = calendar.startOfDay(for: now)
        return SearchPreferences(
            searchArea: .region,
            countryCode: "US",
            stateCodes: [],
            place: nil,
            radiusMiles: 25,
            maxPrice: 150,
            includeUnlistedPrices: true,
            startDate: today,
            endDate: calendar.date(byAdding: .month, value: 3, to: today)!
        )
    }

    /// The date range to actually search. Saved dates can drift into the past,
    /// so the start is never before today, and a range that has fully passed
    /// falls back to the default three months.
    func effectiveDateRange(now: Date = .now, calendar: Calendar = .current) -> (start: Date, end: Date) {
        let today = calendar.startOfDay(for: now)
        let lastDay = calendar.startOfDay(for: endDate)
        guard lastDay >= today else {
            let fallback = Self.makeDefault(now: now, calendar: calendar)
            return fallback.effectiveDateRange(now: now, calendar: calendar)
        }
        let start = max(calendar.startOfDay(for: startDate), today)
        // Search through the end of the last day.
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay)!
        return (start, end)
    }
}

/// Saves the user's search preferences between launches.
@Observable
final class PreferencesStore {
    /// Versioned: settings saved in an older format are set up again.
    private static let storageKey = "searchPreferences.v4"

    private(set) var preferences: SearchPreferences
    private(set) var hasCompletedSetup: Bool
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(SearchPreferences.self, from: $0) }
        preferences = saved ?? .makeDefault()
        hasCompletedSetup = saved != nil
    }

    func save(_ newPreferences: SearchPreferences) {
        preferences = newPreferences
        hasCompletedSetup = true
        if let data = try? JSONEncoder().encode(newPreferences) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
