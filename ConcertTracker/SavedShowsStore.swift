import Foundation
import Observation

/// How the user feels about a show they saved.
enum ShowStatus: String, Codable, CaseIterable {
    case going
    case interested

    var label: String {
        switch self {
        case .going: "Going"
        case .interested: "Interested"
        }
    }

    var systemImage: String {
        switch self {
        case .going: "checkmark.circle.fill"
        case .interested: "star.fill"
        }
    }

    /// The unfilled icon, for a button that isn't selected.
    var outlineSystemImage: String {
        switch self {
        case .going: "checkmark.circle"
        case .interested: "star"
        }
    }
}

/// A show the user marked Going or Interested. The whole concert is saved so it
/// stays in their list even if it later drops out of their search.
struct SavedShow: Codable, Identifiable, Equatable {
    var concert: Concert
    var status: ShowStatus
    /// Why it was recommended, as of the latest search that found it.
    var reason: String?
    /// What the user paid for their ticket to a show they're going to, if they said.
    var paidPrice: Double?

    var id: String { concert.id }
}

/// Keeps the user's Going / Interested shows between launches.
@Observable
final class SavedShowsStore {
    private static let storageKey = "savedShows"

    /// Shown before removing a saved show, because a show that has left the search results
    /// can't be found again once it's removed.
    static let removalWarning = "If this show is no longer in your search results, you won't be able to find it again."

    private(set) var shows: [SavedShow]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shows = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([SavedShow].self, from: $0) } ?? []
    }

    func status(of concertID: String) -> ShowStatus? {
        shows.first { $0.id == concertID }?.status
    }

    /// Saves the show with a status, changes its status, or removes it when `status` is nil.
    func setStatus(_ status: ShowStatus?, for selection: ConcertSelection) {
        // Found by the second break-it run: switching Going to Interested threw away what
        // the user paid, so a mistaken tap lost it. It's kept, hidden, and comes back if
        // they switch to Going again. Removing the show still forgets it.
        let paid = shows.first { $0.id == selection.concert.id }?.paidPrice
        shows.removeAll { $0.id == selection.concert.id }
        if let status {
            shows.append(SavedShow(concert: selection.concert, status: status, reason: selection.reason, paidPrice: paid))
        }
        save()
    }

    /// What the user paid for a show, only while they're going to it.
    func paidPrice(of concertID: String) -> Double? {
        guard let show = shows.first(where: { $0.id == concertID }), show.status == .going else { return nil }
        return show.paidPrice
    }

    /// Records what the user paid for a show they saved, or clears it with nil.
    func setPaidPrice(_ price: Double?, for concertID: String) {
        guard let index = shows.firstIndex(where: { $0.id == concertID }) else { return }
        shows[index].paidPrice = price
        save()
    }

    /// The price in what the user typed, like "120", "$85.50", or "1,200", or nil if it
    /// isn't a believable ticket price.
    ///
    /// Only a plain amount counts, with an optional "$" and spaces around it. Anything else
    /// is turned down rather than guessed at: found by the second break-it run, "12abc34"
    /// was read as $1,234 and "-5" as $5. A comma before exactly two digits at the end
    /// is a decimal point, as some keyboards type it, so "45,50" is $45.50, not $4,550.
    static func paidPrice(fromTypedText text: String) -> Double? {
        var typed = text.trimmingCharacters(in: .whitespaces)
        if typed.hasPrefix("$") { typed = String(typed.dropFirst()).trimmingCharacters(in: .whitespaces) }
        let withPoint = /\d{1,3}(,\d{3})*(\.\d{1,2})?|\d+(\.\d{1,2})?/
        let withDecimalComma = /\d+,\d{2}/
        let normalized: String
        if typed.wholeMatch(of: withDecimalComma) != nil {
            normalized = typed.replacing(",", with: ".")
        } else if typed.wholeMatch(of: withPoint) != nil {
            normalized = typed.replacing(",", with: "")
        } else {
            return nil
        }
        guard let price = Double(normalized), (0.01...50_000).contains(price) else { return nil }
        return (price * 100).rounded() / 100
    }

    /// Brings saved shows up to date with fresh search results: Ticketmaster's latest
    /// listing for each show, and why it was recommended. Shows the search didn't find keep
    /// what they had, and so does a reason the search doesn't give.
    ///
    /// Found by the second break-it run: a saved show kept its artist's rank from the day
    /// it was saved, so My Shows said #35 while the concert list said #43, and kept a name
    /// saved before garbled names were repaired.
    func refresh(from results: ConcertResults) {
        var latestConcerts: [String: Concert] = [:]
        var latestReasons: [String: String] = [:]
        for group in results.recommended + results.revisit + results.genreSections.flatMap(\.groups) {
            for concert in group.concerts {
                latestConcerts[concert.id] = concert
                latestReasons[concert.id] = group.reason
            }
        }
        let updated = shows.map { show in
            var show = show
            show.concert = latestConcerts[show.id] ?? show.concert
            show.reason = latestReasons[show.id] ?? show.reason
            return show
        }
        guard updated != shows else { return }
        shows = updated
        save()
    }

    func remove(_ show: SavedShow) {
        shows.removeAll { $0.id == show.id }
        save()
    }

    /// Shows with this status that haven't happened yet, soonest first.
    func upcoming(_ status: ShowStatus, now: Date = .now) -> [SavedShow] {
        shows.filter { $0.status == status && !$0.concert.hasHappened(now: now) }
            .sorted { $0.concert.sortKey < $1.concert.sortKey }
    }

    /// Shows that have already happened, most recent first.
    func past(now: Date = .now) -> [SavedShow] {
        shows.filter { $0.concert.hasHappened(now: now) }
            .sorted { $0.concert.sortKey > $1.concert.sortKey }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(shows) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

extension Concert {
    /// True once the show's date is before today, in the phone's calendar.
    func hasHappened(now: Date = .now, calendar: Calendar = .current) -> Bool {
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        let todayKey = String(format: "%04d-%02d-%02d", today.year ?? 0, today.month ?? 0, today.day ?? 0)
        return localDate < todayKey
    }
}
