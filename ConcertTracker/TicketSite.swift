import Foundation

/// Other ticket sellers the user can compare prices on. None offers an open
/// API with prices, so these open each site's own search for the show.
enum TicketSite: String, CaseIterable, Identifiable {
    case seatGeek = "SeatGeek"
    case stubHub = "StubHub"
    case vividSeats = "Vivid Seats"

    var id: String { rawValue }

    /// Which site Check Prices opens, chosen in the More menu.
    static let preferredKey = "preferredPriceSite"

    /// The site's search for "<headliner> <city>", like "Brent Faiyaz Chicago".
    func searchURL(for concert: Concert) -> URL? {
        searchURLs(for: concert).first
    }

    /// Searches to try in turn for a show, best first: each of its performer names with the
    /// city, then the headliner alone. Sites can list a show under another of its names:
    /// Ticketmaster's "103.5 Kiss FM's Jingle Ball" is SeatGeek's "iHeartRadio Jingle Ball".
    func searchURLs(for concert: Concert) -> [URL] {
        // "Chicago, IL" -> "Chicago"; the state just adds noise to their searches.
        let city = concert.cityName?.split(separator: ",").first.map(String.init)
        let names = concert.performerNames.isEmpty ? [concert.name] : Array(concert.performerNames.prefix(3))
        let queries = names.map { [$0, city].compactMap { $0 }.joined(separator: " ") } + [names[0]]
        var seen = Set<String>()
        return queries.filter { seen.insert($0).inserted }.compactMap(url(searching:))
    }

    private func url(searching query: String) -> URL? {

        var components: URLComponents
        let queryName: String
        switch self {
        case .seatGeek:
            components = URLComponents(string: "https://seatgeek.com/search")!
            queryName = "search"
        case .stubHub:
            components = URLComponents(string: "https://www.stubhub.com/search")!
            queryName = "q"
        case .vividSeats:
            components = URLComponents(string: "https://www.vividseats.com/search")!
            queryName = "searchTerm"
        }
        components.queryItems = [URLQueryItem(name: queryName, value: query)]
        return components.url
    }
}
