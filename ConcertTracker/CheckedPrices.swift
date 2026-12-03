import Foundation
import Observation

/// The lowest price the user saw for a show on another ticket site and saved to it.
struct CheckedPrice: Codable, Equatable {
    let amount: Double
    /// The site it came from, like "SeatGeek".
    let site: String
    let checkedOn: Date
}

/// Keeps the prices the user saved from other ticket sites, by Ticketmaster show ID,
/// between launches.
@Observable
final class CheckedPricesStore {
    private static let storageKey = "checkedPrices"
    private static let siteChecksKey = "priceSiteChecks"
    /// Replaces "keptOverBudgetShows", which didn't record the budget a show was kept at.
    private static let keptShowsKey = "keptOverBudgetShowsByBudget"
    /// Whether a show's price is saved as soon as it's read, or only with the Save button.
    static let savesAutomaticallyKey = "savesPricesAutomatically"

    private(set) var prices: [String: CheckedPrice]
    /// Shows the user chose to keep in the list even though their saved price is over
    /// budget, with the budget they kept each one at.
    private(set) var keptOverBudget: [String: Int]
    /// When each show was last checked on each site, by show ID then site name, whether or
    /// not that check changed its saved price.
    private(set) var siteChecks: [String: [String: Date]]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        prices = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([String: CheckedPrice].self, from: $0) } ?? [:]
        keptOverBudget = defaults.dictionary(forKey: Self.keptShowsKey) as? [String: Int] ?? [:]
        siteChecks = defaults.data(forKey: Self.siteChecksKey)
            .flatMap { try? JSONDecoder().decode([String: [String: Date]].self, from: $0) } ?? [:]
    }

    /// Notes that a show's price was just read on `site`.
    func recordCheck(concertID: String, on site: TicketSite, at date: Date = .now) {
        siteChecks[concertID, default: [:]][site.rawValue] = date
        if let data = try? JSONEncoder().encode(siteChecks) {
            defaults.set(data, forKey: Self.siteChecksKey)
        }
    }

    /// Whether a show priced on another site has been checked on `site` since that price
    /// was found. Found by the second break-it run: a show SeatGeek priced cheaper stayed
    /// in Check All Prices on StubHub forever, since checking it there saved nothing.
    func wasCheckedSinceItsPrice(concertID: String, on site: TicketSite) -> Bool {
        guard let checked = siteChecks[concertID]?[site.rawValue] else { return false }
        guard let saved = prices[concertID] else { return true }
        return checked >= saved.checkedOn
    }

    func keepShowing(concertID: String, atMaxPrice maxPrice: Int) {
        keptOverBudget[concertID] = maxPrice
        defaults.set(keptOverBudget, forKey: Self.keptShowsKey)
    }

    /// The shows still kept at this budget. Keeping a show at $150 says the user will pay
    /// a bit over $150 for it, not that it should show at any budget, so lowering the
    /// budget below the one it was kept at hides it again.
    func kept(atMaxPrice maxPrice: Int?) -> Set<String> {
        guard let maxPrice else { return [] }
        return Set(keptOverBudget.filter { maxPrice >= $0.value }.keys)
    }

    /// True when this show's saved price is over the budget and the user hasn't kept it,
    /// so the list hides it.
    func hides(concertID: String, maxPrice: Int?) -> Bool {
        guard let price = prices[concertID], let maxPrice else { return false }
        return price.amount > Double(maxPrice) && !kept(atMaxPrice: maxPrice).contains(concertID)
    }

    func save(_ price: CheckedPrice, forConcertID concertID: String) {
        prices[concertID] = price
        storePrices()
    }

    /// Whether a price just read on `site` should go on the ticket. Checking the same site
    /// again always saves, even at the same price, so the ticket and the re-check reminder
    /// know it was just checked. A price from a different site only replaces one that's
    /// higher, so switching sites never loses a cheaper find.
    static func shouldReplace(_ saved: CheckedPrice?, with amount: Double, from site: TicketSite) -> Bool {
        guard let saved else { return true }
        return saved.site == site.rawValue || amount < saved.amount
    }

    private func storePrices() {
        if let data = try? JSONEncoder().encode(prices) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

/// Finds the lowest ticket price printed on a ticket site's event page the user opened.
/// It looks for price labels and dollar amounts rather than one exact spot on the page,
/// so it keeps working when the site changes its layout.
enum PriceReader {
    /// The script that collects a page's possible prices. StubHub and Vivid Seats don't
    /// label their prices (StubHub's "$715" sat in a span with class "bway-jjASPD"), so on
    /// those every element whose whole text is a dollar amount is read as well.
    static func pageScript(for url: URL?) -> String {
        guard let url, let site = site(of: url), site != .seatGeek else { return pageScript }
        return pageScript + "\n" + amountsScript
    }

    /// Every element whose whole text is a single dollar amount, like "$715".
    private static let amountsScript = """
        .concat(Array.from(document.querySelectorAll('body *'))
          .filter(element => element.children.length === 0 && /^\\s*\\$\\s?[\\d,]+(\\.\\d{2})?\\s*$/.test(element.textContent))
          .map(element => element.textContent))
        """

    /// Collects the text of everything on the page labeled as a price.
    static let pageScript = """
        (() => {
          const labeled = '[data-testid*="price" i], [data-test*="price" i], [class*="price" i], [aria-label*="price" i]';
          return Array.from(document.querySelectorAll(labeled))
            .map(element => (element.getAttribute('aria-label') || '') + ' ' + (element.innerText || ''));
        })()
        """

    /// Ticket prices below this are fees or discounts ("$5 off"), not tickets.
    private static let lowestRealPrice: Double = 10
    private static let highestRealPrice: Double = 50_000

    /// The lowest dollar amount in the texts that could be a ticket price.
    static func lowestPrice(in texts: [String]) -> Double? {
        let dollars = /\$\s?((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{2})?)/
        let amounts = texts.flatMap { text in
            text.matches(of: dollars).compactMap { Double($0.output.1.replacing(",", with: "")) }
        }
        return amounts.filter { (lowestRealPrice...highestRealPrice).contains($0) }.min()
    }

    /// What kind of page is open, compared with the show the user is pricing.
    enum Page: Equatable {
        /// A search or artist page, which lists many shows' prices.
        case notAShow
        /// One show's page, but for a different date than the user's show.
        case otherShow
        case thisShow
    }

    /// Only a single show's page lists that show's prices. Each site puts the performer
    /// and the show's date in its address, so the same tour on another night, or another
    /// artist's show that night, isn't mistaken for it:
    /// - SeatGeek: "/the-neighbourhood-tickets/chicago-…-2026-11-18-7-pm/concert/17000000"
    /// - StubHub: "/r-b-only-live-allentown-tickets-12-4-2026/event/162116027/"
    /// - Vivid Seats: "/rnb-only-live-tickets-chicago-house-of-blues-12-31-2026/production/7560858"
    static func page(_ url: URL?, for concert: Concert) -> Page {
        guard isShowPage(url), let url, let site = site(of: url) else { return .notAShow }
        let path = url.path().lowercased()
        // The sites list parking passes as their own events on the same night.
        guard !path.contains("parking") else { return .otherShow }
        return path.contains(dateInAddress(concert.localDate, on: site)) && mentionsHeadliner(path, of: concert)
            ? .thisShow : .otherShow
    }

    /// Whether the page is a single show's page on one of the ticket sites, this show or not.
    static func isShowPage(_ url: URL?) -> Bool {
        guard let url, let site = site(of: url) else { return false }
        let path = url.path()
        switch site {
        case .seatGeek: return path.contains("-tickets/")
        case .stubHub: return path.contains("/event/")
        case .vividSeats: return path.contains("/production/")
        }
    }

    static func site(of url: URL) -> TicketSite? {
        guard let host = url.host() else { return nil }
        if host.hasSuffix("seatgeek.com") { return .seatGeek }
        if host.hasSuffix("stubhub.com") { return .stubHub }
        if host.hasSuffix("vividseats.com") { return .vividSeats }
        return nil
    }

    /// How a site writes "2026-12-04" in its addresses. The surrounding characters are
    /// included so that December 4 isn't found inside "12-14-2026".
    static func dateInAddress(_ localDate: String, on site: TicketSite) -> String {
        let parts = localDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return localDate }
        let monthDayYear = "\(parts[1])-\(parts[2])-\(parts[0])"
        switch site {
        case .seatGeek: return "-\(localDate)"
        case .stubHub: return "tickets-\(monthDayYear)/"
        case .vividSeats: return "-\(monthDayYear)/production"
        }
    }

    /// When SeatGeek finds no good match for a search, it can send it straight to some
    /// other event, adding the search as "oq=" to the address. Searching "Rhye Chicago"
    /// opened the Jingle Ball in testing.
    static func isSearchRedirect(_ url: URL?) -> Bool {
        url?.query()?.contains("oq=") == true
    }

    /// Every link on the page, so the price checker can find this show's own page among an
    /// artist's dates.
    static let linksScript = """
        (() => Array.from(document.querySelectorAll('a[href]')).map(link => link.href))()
        """

    /// The link to this show's own page among `links`, if the page lists it: Matt found
    /// SeatGeek's search stopping on Calvin Harris's page of dates instead of the show.
    static func showLink(in links: [String], for concert: Concert) -> URL? {
        links.lazy.compactMap(URL.init(string:)).first { page($0, for: concert) == .thisShow }
    }

    /// Whether the page is a search that found nothing, which a show listed under another
    /// name gets.
    static let noResultsScript = """
        (() => location.pathname.startsWith('/search') && /aren.t any events/i.test(document.body.innerText))()
        """

    /// Whether a page's address names one of the show's performers. Only the address's
    /// performer part counts, what comes before "-tickets" ("/rufus-du-sol-tickets/…"),
    /// and every telling word of a name has to be there as a whole word, ignoring accents
    /// ("Beyoncé" is "beyonce"). Found by the second break-it run: one word anywhere used
    /// to do, so a band named Chicago matched every Chicago show and "Rüfüs Du Sol" matched
    /// Soldier Field. Each of the show's names is tried, since sites list some shows under
    /// another of them ("iheartradio-jingle-ball" for "103.5 Kiss FM's Jingle Ball").
    private static func mentionsHeadliner(_ path: String, of concert: Concert) -> Bool {
        let performerPart = path.split(separator: "/").first.map(String.init) ?? ""
        let beforeTickets = performerPart.range(of: "-tickets").map { String(performerPart[..<$0.lowerBound]) } ?? performerPart
        let addressWords = Set(words(in: beforeTickets))
        let names = concert.performerNames.isEmpty ? [concert.name] : Array(concert.performerNames.prefix(3))
        return names.contains { name in
            let nameWords = words(in: name)
            let telling = nameWords.filter { $0.count >= 3 && $0 != "the" && $0 != "and" }
            // Nothing to go on (a name of symbols or very short words): don't turn the page down for it.
            guard !telling.isEmpty else { return true }
            return telling.allSatisfy(addressWords.contains)
        }
    }

    /// The lowercase, accent-free words in a name or address, split at anything that
    /// isn't a letter or digit.
    private static func words(in text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }
}

extension Concert {
    /// This show with a saved price brought up to date, for a show that may already carry
    /// an older saved price (one opened before a re-check). An already-saved price is
    /// replaced outright; otherwise it's the lower of Ticketmaster's and the saved one.
    func updatingCheckedPrice(_ checked: CheckedPrice?) -> Concert {
        guard priceSource != nil else { return applyingCheckedPrice(checked) }
        guard let checked else { return self }
        var updated = self
        updated.priceRange = PriceRange(min: checked.amount, max: checked.amount, currencyCode: "USD")
        updated.priceSource = checked.site
        updated.priceCheckedOn = checked.checkedOn
        return updated
    }

    /// This show with the lower of its Ticketmaster price and a price the user saved.
    func applyingCheckedPrice(_ checked: CheckedPrice?) -> Concert {
        guard let checked, checked.amount < (priceRange?.min ?? .infinity) else { return self }
        var priced = self
        priced.priceRange = PriceRange(min: checked.amount, max: checked.amount, currencyCode: "USD")
        priced.priceSource = checked.site
        priced.priceCheckedOn = checked.checkedOn
        return priced
    }
}

extension ConcertResults {
    /// Shows hidden because the price the user saved is over the budget, soonest first,
    /// with that price filled in.
    func hiddenByCheckedPrices(_ prices: [String: CheckedPrice], maxPrice: Int?, kept: Set<String> = []) -> [Concert] {
        guard let maxPrice else { return [] }
        var seenIDs = Set<String>()
        return (recommended + revisit + genreSections.flatMap(\.groups))
            .flatMap(\.concerts)
            .filter { seenIDs.insert($0.id).inserted && !kept.contains($0.id) }
            .map { $0.applyingCheckedPrice(prices[$0.id]) }
            .filter { concert in
                guard concert.priceSource != nil, let price = concert.priceRange else { return false }
                return price.min > Double(maxPrice)
            }
            .sorted { $0.sortKey < $1.sortKey }
    }

    /// The results with saved prices filled in. Shows whose saved price is over the
    /// budget are left out, the same as shows Ticketmaster prices over it, unless the
    /// user chose to keep them. Without `includeUnpriced`, shows with no price from
    /// Ticketmaster or a saved one are left out too.
    func applyingCheckedPrices(
        _ prices: [String: CheckedPrice],
        maxPrice: Int?,
        kept: Set<String> = [],
        includeUnpriced: Bool = true
    ) -> ConcertResults {
        guard !prices.isEmpty || !includeUnpriced else { return self }
        func priced(_ groups: [ConcertGroup]) -> [ConcertGroup] {
            groups.compactMap { group in
                let concerts = group.concerts
                    .map { $0.applyingCheckedPrice(prices[$0.id]) }
                    .filter { concert in
                        guard let price = concert.priceRange else { return includeUnpriced }
                        guard concert.priceSource != nil, !kept.contains(concert.id), let maxPrice else { return true }
                        return price.min <= Double(maxPrice)
                    }
                return concerts.isEmpty ? nil : ConcertGroup(concerts: concerts, reason: group.reason)
            }
        }
        var results = ConcertResults(
            recommended: priced(recommended),
            revisit: priced(revisit),
            genreSections: genreSections.compactMap { section in
                let groups = priced(section.groups)
                return groups.isEmpty ? nil : GenreRecommendation(genre: section.genre, groups: groups)
            }
        )
        results.profile = profile
        return results
    }
}
