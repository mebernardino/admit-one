import Foundation

/// The same shows as the concert list, organized by date for the calendar view.
/// Days are keyed like Ticketmaster's local dates: "2026-11-05".
struct ConcertCalendar: Equatable {
    struct Show: Identifiable, Equatable {
        let concert: Concert
        /// Why this show was recommended, if it was.
        let reason: String?

        var id: String { concert.id }
    }

    struct Day: Equatable {
        var going: [Show] = []
        var yourArtists: [Show] = []
        var mightLike: [Show] = []
    }

    /// The days that get a "Going" label, soonest first.
    let daysYouAreGoing: [String]
    /// The days that get a star, soonest first.
    let daysWithYourArtists: [String]
    private let days: [String: Day]

    init(results: ConcertResults, goingShows: [SavedShow] = []) {
        var days: [String: Day] = [:]
        // Most personal first, so a show in two places is listed under the one that means
        // the most: shows they're going to, then artists they listen to, then genre matches.
        var seenIDs = Set<String>()
        for show in goingShows where seenIDs.insert(show.id).inserted {
            days[show.concert.localDate, default: Day()].going.append(Show(concert: show.concert, reason: show.reason))
        }
        for group in results.recommended + results.revisit {
            for concert in group.concerts where seenIDs.insert(concert.id).inserted {
                days[concert.localDate, default: Day()].yourArtists.append(Show(concert: concert, reason: group.reason))
            }
        }
        for group in results.genreSections.flatMap(\.groups) {
            for concert in group.concerts where seenIDs.insert(concert.id).inserted {
                days[concert.localDate, default: Day()].mightLike.append(Show(concert: concert, reason: group.reason))
            }
        }
        for key in days.keys {
            days[key]?.going.sort { $0.concert.sortKey < $1.concert.sortKey }
            days[key]?.yourArtists.sort { $0.concert.sortKey < $1.concert.sortKey }
            days[key]?.mightLike.sort { $0.concert.sortKey < $1.concert.sortKey }
        }
        self.days = days
        daysYouAreGoing = days.filter { !$0.value.going.isEmpty }.keys.sorted()
        daysWithYourArtists = days.filter { !$0.value.yourArtists.isEmpty }.keys.sorted()
    }

    func day(_ dayKey: String) -> Day {
        days[dayKey] ?? Day()
    }

    /// The next starred day, so the calendar opens on something to look at, or else today.
    func dayToOpenOn(today: String) -> String {
        daysWithYourArtists.first { $0 >= today } ?? today
    }

    static func dayKey(for components: DateComponents) -> String? {
        guard let year = components.year, let month = components.month, let day = components.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func components(forDayKey dayKey: String) -> DateComponents? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return DateComponents(year: parts[0], month: parts[1], day: parts[2])
    }
}
