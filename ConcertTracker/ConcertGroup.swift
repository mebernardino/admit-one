import Foundation

/// One artist's shows within a section, shown as a single row that expands
/// into its dates when there's more than one.
struct ConcertGroup: Identifiable, Equatable {
    /// Soonest first.
    let concerts: [Concert]
    /// Why this artist was recommended, if they were.
    let reason: String?

    var id: String { concerts[0].id }
    var first: Concert { concerts[0] }

    /// The headlining artist, for sorting by name.
    var artistName: String { first.performerNames.first ?? first.name }

    /// The artist's name for a group of shows (tour names vary from night to
    /// night), or the full event name for a single show.
    var title: String {
        concerts.count > 1 ? (first.performerNames.first ?? first.name) : first.name
    }

    var priceRange: PriceRange? {
        let prices = concerts.compactMap(\.priceRange)
        guard let cheapest = prices.min(by: { $0.min < $1.min }), let priciest = prices.max(by: { $0.max < $1.max }) else { return nil }
        return PriceRange(min: cheapest.min, max: priciest.max, currencyCode: cheapest.currencyCode)
    }

    /// "Soldier Field · Chicago, IL" when every show is at one venue, otherwise "3 venues".
    var locationText: String? {
        let venues = Set(concerts.map(\.locationText))
        return venues.count == 1 ? first.locationText : "\(venues.count) venues"
    }

    /// "Oct 13 – 15", "Nov 30 – Dec 2", or "Dec 30, 2026 – Jan 2, 2027".
    func dateRangeText(locale: Locale = .current) -> String {
        Self.dateRangeText(from: first.localDate, to: concerts[concerts.count - 1].localDate, locale: locale)
    }

    static func dateRangeText(from firstDay: String, to lastDay: String, locale: Locale = .current) -> String {
        let utc = TimeZone(identifier: "UTC")!
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = utc
        parser.dateFormat = "yyyy-MM-dd"
        guard let start = parser.date(from: firstDay), let end = parser.date(from: lastDay) else { return firstDay }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let monthDay = Date.FormatStyle(timeZone: utc).locale(locale).month(.abbreviated).day()
        let dayOnly = Date.FormatStyle(timeZone: utc).locale(locale).day()
        let full = monthDay.year()

        if calendar.isDate(start, inSameDayAs: end) { return start.formatted(monthDay) }
        guard calendar.component(.year, from: start) == calendar.component(.year, from: end) else {
            return "\(start.formatted(full)) – \(end.formatted(full))"
        }
        let sameMonth = calendar.component(.month, from: start) == calendar.component(.month, from: end)
        return "\(start.formatted(monthDay)) – \(end.formatted(sameMonth ? dayOnly : monthDay))"
    }

    /// Groups shows by their headlining artist, keeping the order groups first appear in.
    static func grouping(_ concerts: [Concert], reasons: [String: String] = [:]) -> [ConcertGroup] {
        var order: [String] = []
        var groups: [String: [Concert]] = [:]
        for concert in concerts {
            let key = ArtistName.normalized(concert.performerNames.first ?? concert.name)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(concert)
        }
        return order.map { key in
            let shows = groups[key]!
            // Shows arrive best match first, so the first reason found is the strongest.
            return ConcertGroup(
                concerts: shows.sorted { $0.sortKey < $1.sortKey },
                reason: shows.lazy.compactMap { reasons[$0.id] }.first
            )
        }
    }
}
