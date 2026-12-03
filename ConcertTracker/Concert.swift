import Foundation

struct PriceRange: Hashable, Codable {
    let min: Double
    let max: Double
    let currencyCode: String

    var displayText: String {
        if min == max { return min.priceText(currencyCode: currencyCode) }
        return "\(min.priceText(currencyCode: currencyCode)) – \(max.priceText(currencyCode: currencyCode))"
    }

    /// The cheapest ticket and where it's sold, like "from $50.65 · Ticketmaster": a price
    /// saved from another site names that site, and otherwise it's Ticketmaster's.
    func fromText(site: String?, separator: String = "·") -> String {
        "from \(min.priceText(currencyCode: currencyCode)) \(separator) \(site ?? "Ticketmaster")"
    }
}

extension Double {
    /// A price as it's printed on tickets: whole dollars, with cents only when there are
    /// some, so $149.99 isn't rounded to a $150 that looks over a $149 budget.
    func priceText(currencyCode: String = "USD") -> String {
        let hasCents = (self * 100).rounded().truncatingRemainder(dividingBy: 100) != 0
        return formatted(.currency(code: currencyCode).precision(.fractionLength(hasCents ? 2 : 0)))
    }
}

/// One upcoming concert from Ticketmaster.
struct Concert: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    /// Everyone performing, headliner first.
    let performerNames: [String]
    /// Ticketmaster genre and sub-genre IDs, for genre recommendations.
    let genreIDs: [String]
    /// Date and time in the venue's own time zone, as Ticketmaster lists them.
    let localDate: String
    let localTime: String?
    let venueName: String?
    let cityName: String?
    /// Street address, like "1901 W Madison St, Chicago, IL 60612".
    var venueAddress: String?
    var venueLatitude: Double?
    var venueLongitude: Double?
    /// The venue's own parking notes, when Ticketmaster has them.
    var parkingInfo: String?
    /// A picture of the venue's seating layout, when Ticketmaster has one.
    var seatMapURL: URL?
    var priceRange: PriceRange?
    /// Where the price came from when it isn't Ticketmaster, like "SeatGeek".
    var priceSource: String?
    /// When that price was read. Ticketmaster's prices are fresh with every load, so
    /// only prices from other sites have one.
    var priceCheckedOn: Date?
    let genre: String?
    let imageURL: URL?
    let ticketURL: URL?
    let isCancelled: Bool

    /// Used to sort concerts soonest first.
    var sortKey: String { localDate + (localTime ?? "") }

    var displayDate: String {
        // Parse and format in UTC so the venue's local wall-clock time is shown unchanged.
        let utc = TimeZone(identifier: "UTC")!
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = utc
        parser.dateFormat = localTime == nil ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm:ss"
        guard let date = parser.date(from: localTime.map { "\(localDate) \($0)" } ?? localDate) else {
            return localDate
        }
        var style = Date.FormatStyle(date: .abbreviated, time: localTime == nil ? .omitted : .shortened, timeZone: utc)
        style = style.weekday(.abbreviated)
        return date.formatted(style)
    }

    /// Just the start time, like "8:00 PM", in the venue's local time.
    var displayTime: String? {
        guard let localTime else { return nil }
        let utc = TimeZone(identifier: "UTC")!
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = utc
        parser.dateFormat = "HH:mm:ss"
        return parser.date(from: localTime)?.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: utc))
    }

    /// The date printed on a ticket stub, like NOV / 30 / MON / 8:00 PM, in the venue's local time.
    struct StubDate: Equatable {
        let month: String
        let day: String
        let weekday: String
        let time: String?
    }

    var stubDate: StubDate? {
        let utc = TimeZone(identifier: "UTC")!
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = utc
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: localDate) else { return nil }
        let style = Date.FormatStyle(timeZone: utc)
        return StubDate(
            month: date.formatted(style.month(.abbreviated)).uppercased(),
            day: date.formatted(style.day()),
            weekday: date.formatted(style.weekday(.abbreviated)).uppercased(),
            time: displayTime
        )
    }

    var locationText: String? {
        let parts = [venueName, cityName].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Applies the filters Ticketmaster can't do for us, and puts concerts in order.
enum ConcertFilter {
    static func apply(_ concerts: [Concert], preferences: SearchPreferences) -> [Concert] {
        var seenIDs = Set<String>()
        return withoutDuplicateListings(concerts.filter { !$0.isCancelled && seenIDs.insert($0.id).inserted })
            .filter { isWithinBudget($0, preferences: preferences) }
            .sorted { $0.sortKey < $1.sortKey }
    }

    /// Ticketmaster sometimes lists one show twice (for example once on Ticketmaster and
    /// once on TicketWeb). Listings with the same headliner, venue, and start time are
    /// merged, keeping the one with a price, or else the one with the fuller name.
    static func withoutDuplicateListings(_ concerts: [Concert]) -> [Concert] {
        var bestByShow: [String: Concert] = [:]
        var order: [String] = []
        for concert in concerts {
            let key = showKey(for: concert)
            guard let current = bestByShow[key] else {
                bestByShow[key] = concert
                order.append(key)
                continue
            }
            if isBetterListing(concert, than: current) { bestByShow[key] = concert }
        }
        return order.compactMap { bestByShow[$0] }
    }

    private static func showKey(for concert: Concert) -> String {
        // Without a venue or headliner there's nothing reliable to match on.
        guard let venue = concert.venueName, let headliner = concert.performerNames.first else { return concert.id }
        return [ArtistName.normalized(headliner), venue.lowercased(), concert.sortKey].joined(separator: "|")
    }

    private static func isBetterListing(_ candidate: Concert, than current: Concert) -> Bool {
        if (candidate.priceRange != nil) != (current.priceRange != nil) { return candidate.priceRange != nil }
        return candidate.name.count > current.name.count
    }

    private static func isWithinBudget(_ concert: Concert, preferences: SearchPreferences) -> Bool {
        guard let priceRange = concert.priceRange else { return preferences.includeUnlistedPrices }
        guard let maxPrice = preferences.maxPrice else { return true }
        return priceRange.min <= Double(maxPrice)
    }
}

extension Concert {
    /// How long ago a price from another site was checked, short enough for a ticket:
    /// "just now", "5m ago", "3h ago", "2d ago", "3w ago". Matt wanted it clear that these
    /// prices don't update on their own, down to the minute.
    func priceAge(now: Date = .now) -> String? {
        guard priceSource != nil, let checked = priceCheckedOn else { return nil }
        let minutes = Int(now.timeIntervalSince(checked) / 60)
        switch minutes {
        case ..<1: return "just now"
        case 1..<60: return "\(minutes)m ago"
        case 60..<(24 * 60): return "\(minutes / 60)h ago"
        case (24 * 60)..<(14 * 24 * 60): return "\(minutes / (24 * 60))d ago"
        default: return "\(minutes / (7 * 24 * 60))w ago"
        }
    }
}
