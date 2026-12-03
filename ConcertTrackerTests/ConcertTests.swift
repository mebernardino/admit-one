import Foundation
import Testing
import UserNotifications
@testable import ConcertTracker

private func makeConcert(
    id: String,
    name: String? = nil,
    performers: [String] = [],
    genreIDs: [String] = [],
    date: String = "2026-11-14",
    time: String? = "20:00:00",
    price: PriceRange? = nil,
    venue: String? = nil,
    isCancelled: Bool = false
) -> Concert {
    Concert(
        id: id, name: name ?? "Show \(id)", performerNames: performers, genreIDs: genreIDs, localDate: date, localTime: time,
        venueName: venue, cityName: nil, priceRange: price, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: isCancelled
    )
}

struct ConcertFilterTests {
    private let cheap = PriceRange(min: 40, max: 90, currencyCode: "USD")
    private let pricey = PriceRange(min: 250, max: 600, currencyCode: "USD")

    @Test func hidesShowsWhoseCheapestTicketIsOverBudget() {
        var preferences = SearchPreferences.makeDefault()
        preferences.maxPrice = 150
        let result = ConcertFilter.apply(
            [makeConcert(id: "cheap", price: cheap), makeConcert(id: "pricey", price: pricey)],
            preferences: preferences
        )
        #expect(result.map(\.id) == ["cheap"])
    }

    @Test func noMaxPriceKeepsEverything() {
        var preferences = SearchPreferences.makeDefault()
        preferences.maxPrice = nil
        let result = ConcertFilter.apply([makeConcert(id: "pricey", price: pricey)], preferences: preferences)
        #expect(result.count == 1)
    }

    @Test func unlistedPricesFollowTheToggle() {
        var preferences = SearchPreferences.makeDefault()
        let unlisted = [makeConcert(id: "unknown")]
        #expect(ConcertFilter.apply(unlisted, preferences: preferences).count == 1)
        preferences.includeUnlistedPrices = false
        #expect(ConcertFilter.apply(unlisted, preferences: preferences).isEmpty)
    }

    @Test func dropsCancelledAndDuplicateShowsAndSortsSoonestFirst() {
        let result = ConcertFilter.apply([
            makeConcert(id: "late", date: "2026-12-01"),
            makeConcert(id: "early", date: "2026-10-20"),
            makeConcert(id: "early", date: "2026-10-20"),
            makeConcert(id: "cancelled", date: "2026-10-10", isCancelled: true),
        ], preferences: .makeDefault())
        #expect(result.map(\.id) == ["early", "late"])
    }

    /// Ticketmaster listed Phillip Phillips at Thalia Hall twice: once without a price
    /// on Ticketmaster and once with one on TicketWeb.
    @Test func mergesTheSameShowListedTwiceKeepingThePricedListing() {
        let result = ConcertFilter.apply([
            makeConcert(id: "ticketmaster", name: "Phillip Phillips", performers: ["Phillip Phillips"], venue: "Thalia Hall"),
            makeConcert(
                id: "ticketweb", name: "Phillip Phillips - Let's Go Far Tour with Katie Lynne Sharbaugh",
                performers: ["Phillip Phillips", "Katie Lynne Sharbaugh"], price: cheap, venue: "Thalia Hall"
            ),
        ], preferences: .makeDefault())
        #expect(result.map(\.id) == ["ticketweb"])
    }

    @Test func keepsSeparateShowsByTheSameArtist() {
        let result = ConcertFilter.apply([
            makeConcert(id: "early", performers: ["Muna"], time: "18:00:00", venue: "Metro"),
            makeConcert(id: "late", performers: ["Muna"], time: "21:00:00", venue: "Metro"),
            makeConcert(id: "elsewhere", performers: ["Muna"], time: "21:00:00", venue: "Riviera"),
        ], preferences: .makeDefault())
        #expect(result.count == 3)
    }
}

struct SearchPreferencesTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = ISO8601DateFormatter().date(from: "2026-10-07T15:00:00Z")!

    @Test func startDateInThePastMovesUpToToday() {
        var preferences = SearchPreferences.makeDefault(now: now, calendar: calendar)
        preferences.startDate = calendar.date(byAdding: .day, value: -10, to: now)!
        #expect(preferences.effectiveDateRange(now: now, calendar: calendar).start == calendar.startOfDay(for: now))
    }

    @Test func searchIncludesTheWholeLastDay() {
        let preferences = SearchPreferences.makeDefault(now: now, calendar: calendar)
        let range = preferences.effectiveDateRange(now: now, calendar: calendar)
        let expectedEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: preferences.endDate))!
        #expect(range.end == expectedEnd)
    }

    @Test func rangeThatHasPassedFallsBackToTheNextThreeMonths() {
        var preferences = SearchPreferences.makeDefault(now: now, calendar: calendar)
        preferences.startDate = calendar.date(byAdding: .month, value: -3, to: now)!
        preferences.endDate = calendar.date(byAdding: .month, value: -2, to: now)!
        let range = preferences.effectiveDateRange(now: now, calendar: calendar)
        #expect(range.start == calendar.startOfDay(for: now))
        #expect(range.end > calendar.date(byAdding: .month, value: 3, to: calendar.startOfDay(for: now))!)
    }

    @Test func statesAreSummarizedReadably() {
        var preferences = SearchPreferences.makeDefault()
        #expect(preferences.areaSummary == "No states chosen")
        preferences.stateCodes = ["IL"]
        #expect(preferences.areaSummary == "Illinois")
        preferences.stateCodes = ["IL", "IN"]
        #expect(preferences.areaSummary == "Illinois & Indiana")
        preferences.stateCodes = ["IL", "IN", "WI"]
        #expect(preferences.areaSummary == "IL, IN, WI")
    }

    @Test func otherCountriesAreSearchedWholeAndNeedNoStates() {
        var preferences = SearchPreferences.makeDefault()
        #expect(!preferences.hasSearchArea)
        preferences.countryCode = "GB"
        #expect(!preferences.searchesByState)
        #expect(preferences.hasSearchArea)
        #expect(SearchPreferences.countryName("GB", locale: Locale(identifier: "en_US")) == "United Kingdom")
    }

    @Test func everyStateHasAUniqueCode() {
        #expect(USState.all.count == 51)
        #expect(Set(USState.all.map(\.code)).count == USState.all.count)
    }

    @Test func savedPreferencesSurviveARestart() throws {
        let defaults = try #require(UserDefaults(suiteName: "SearchPreferencesTests"))
        defaults.removePersistentDomain(forName: "SearchPreferencesTests")
        #expect(PreferencesStore(defaults: defaults).hasCompletedSetup == false)

        var preferences = SearchPreferences.makeDefault()
        preferences.stateCodes = ["IL", "IN"]
        preferences.countryCode = "US"
        preferences.maxPrice = 80
        PreferencesStore(defaults: defaults).save(preferences)

        let reloaded = PreferencesStore(defaults: defaults)
        #expect(reloaded.hasCompletedSetup)
        #expect(reloaded.preferences == preferences)
    }
}

struct TicketmasterTests {
    @Test func artistMatchIsExactIgnoringCaseAndAccents() {
        let attractions = [
            AttractionDTO(id: "tribute", name: "Beyonce Tribute Night"),
            AttractionDTO(id: "real", name: "Beyoncé"),
        ]
        #expect(TicketmasterAPI.bestMatch(for: "beyonce", in: attractions)?.attractionID == "real")
        #expect(TicketmasterAPI.bestMatch(for: "Muse", in: attractions) == nil)
    }

    @Test func decodesAnEventWithVenuePriceAndGenre() throws {
        let json = """
        {"_embedded": {"events": [{
            "id": "E1", "name": "Phoebe Bridgers: The Reunion Tour",
            "url": "https://www.ticketmaster.com/event/E1",
            "images": [
                {"url": "https://s1.ticketm.net/big.jpg", "width": 1024},
                {"url": "https://s1.ticketm.net/small.jpg", "width": 305},
                {"url": "https://s1.ticketm.net/tiny.jpg", "width": 100}
            ],
            "dates": {"start": {"localDate": "2026-11-14", "localTime": "19:30:00"}, "status": {"code": "onsale"}},
            "priceRanges": [
                {"type": "standard", "currency": "USD", "min": 45.5, "max": 120.0},
                {"type": "standard including fees", "currency": "USD", "min": 55.0, "max": 140.0}
            ],
            "classifications": [{"genre": {"id": "rock", "name": "Rock"}, "subGenre": {"id": "alt", "name": "Alternative Rock"}}],
            "seatmap": {"staticUrl": "https://maps.ticketmaster.com/aragon.gif"},
            "_embedded": {"attractions": [{"name": "Phoebe Bridgers"}, {"name": "Muna"}], "venues": [{
                "name": "Aragon Ballroom", "city": {"name": "Chicago"}, "state": {"stateCode": "IL"},
                "address": {"line1": "1106 W Lawrence Ave"}, "postalCode": "60640",
                "location": {"latitude": "41.9693", "longitude": "-87.6578"},
                "parkingDetail": "  Street parking only.  "
            }]}
        }]}}
        """
        let events = try JSONDecoder().decode(EventSearchResponse.self, from: Data(json.utf8)).embedded?.events ?? []
        let decoded = events.first.flatMap { Concert(ticketmasterEvent: $0) }
        let concert = try #require(decoded)

        #expect(concert.priceRange == PriceRange(min: 45.5, max: 140, currencyCode: "USD"))
        #expect(concert.genre == "Rock")
        #expect(concert.performerNames == ["Phoebe Bridgers", "Muna"])
        #expect(concert.genreIDs == ["rock", "alt"])
        #expect(concert.locationText == "Aragon Ballroom · Chicago, IL")
        #expect(concert.imageURL == URL(string: "https://s1.ticketm.net/small.jpg"))
        #expect(concert.isCancelled == false)
        #expect(concert.venueAddress == "1106 W Lawrence Ave, Chicago, IL 60640")
        #expect(concert.venueLatitude == 41.9693)
        #expect(concert.parkingInfo == "Street parking only.")
        #expect(concert.seatMapURL == URL(string: "https://maps.ticketmaster.com/aragon.gif"))
    }

    @Test func eventWithoutPricesOrGenreStillDecodes() throws {
        let json = #"{"_embedded": {"events": [{"id": "E2", "name": "Small Show", "dates": {"start": {"localDate": "2026-12-01"}}, "classifications": [{"genre": {"name": "Undefined"}}]}]}}"#
        let events = try JSONDecoder().decode(EventSearchResponse.self, from: Data(json.utf8)).embedded?.events ?? []
        let decoded = events.first.flatMap { Concert(ticketmasterEvent: $0) }
        let concert = try #require(decoded)
        #expect(concert.priceRange == nil)
        #expect(concert.genre == nil)
        #expect(concert.locationText == nil)
    }

    @Test func performerWithoutANameIsSkippedInsteadOfFailingTheSearch() throws {
        // Regression: one nameless performer used to make the whole concert search fail.
        let json = #"{"_embedded": {"events": [{"id": "E3", "name": "Festival", "dates": {"start": {"localDate": "2026-12-05"}}, "_embedded": {"attractions": [{"id": "A1"}, {"id": "A2", "name": "Real Band"}]}}]}}"#
        let events = try JSONDecoder().decode(EventSearchResponse.self, from: Data(json.utf8)).embedded?.events ?? []
        let decoded = events.first.flatMap { Concert(ticketmasterEvent: $0) }
        let concert = try #require(decoded)
        #expect(concert.performerNames == ["Real Band"])
    }

    @Test func emptySearchResultDecodesToNoEvents() throws {
        let json = #"{"page": {"size": 200, "totalElements": 0}}"#
        let response = try JSONDecoder().decode(EventSearchResponse.self, from: Data(json.utf8))
        #expect(response.embedded == nil)
    }
}

struct TypedNumberTests {
    private let priceLimit = SearchPreferences.maxPriceLimit

    @Test func readsATypedNumber() {
        #expect(SearchPreferences.wholeNumber(fromTypedText: "75", within: priceLimit) == 75)
    }

    @Test func keepsTypedNumbersWithinLimits() {
        #expect(SearchPreferences.wholeNumber(fromTypedText: "90000", within: priceLimit) == priceLimit.upperBound)
        #expect(SearchPreferences.wholeNumber(fromTypedText: "0", within: priceLimit) == priceLimit.lowerBound)
    }

    @Test func ignoresSymbolsAndTextThatIsNotANumber() {
        #expect(SearchPreferences.wholeNumber(fromTypedText: "", within: priceLimit) == nil)
        #expect(SearchPreferences.wholeNumber(fromTypedText: "cheap", within: priceLimit) == nil)
        #expect(SearchPreferences.wholeNumber(fromTypedText: "$85", within: priceLimit) == 85)
    }
}

struct RecommendationTests {
    private let pop = MusicGenre(id: "pop", name: "Pop")
    private let rnb = MusicGenre(id: "rnb", name: "R&B")
    private let altRock = MusicGenre(id: "alt", name: "Alternative Rock")

    @Test func favoriteGenresAreTheMostCommonFirst() {
        let artists = [
            TicketmasterArtist(attractionID: "1", genre: rnb),
            TicketmasterArtist(attractionID: "2", genre: pop),
            TicketmasterArtist(attractionID: "3", genre: pop),
            TicketmasterArtist(attractionID: "4", genre: nil),
            TicketmasterArtist(attractionID: "5", genre: altRock),
        ]
        // Pop has the most artists; R&B and Alternative Rock tie, and R&B's artist was listened to more.
        #expect(ConcertFinder.favoriteGenres(of: artists, count: 2) == [pop, rnb])
    }

    private func profile(_ entries: [ArtistSignals]) -> ListeningProfile {
        Dictionary(uniqueKeysWithValues: entries.map { (ArtistName.normalized($0.displayName), $0) })
    }

    @Test func showsByYourArtistsAreRecommendedAndTheRestFillGenres() {
        let results = ConcertFinder.organize(
            [
                makeConcert(id: "yours", performers: ["Opener", "Phoebe Bridgers"], genreIDs: ["alt"]),
                makeConcert(id: "genre", performers: ["Someone New"], genreIDs: ["rock", "alt"]),
                makeConcert(id: "unrelated", performers: ["Polka Band"], genreIDs: ["polka"]),
            ],
            profile: profile([ArtistSignals(displayName: "Phoebe Bridgers", likedSongs: 3)]),
            favoriteGenres: [pop, altRock]
        )
        #expect(results.recommended.map(\.id) == ["yours"])
        #expect(results.genreSections.map(\.genre) == [altRock])
        #expect(results.genreSections.first?.groups.map(\.id) == ["genre"])
    }

    @Test func recommendedShowsAreSortedByScoreThenDate() {
        let results = ConcertFinder.organize(
            [
                makeConcert(id: "casual-early", performers: ["Casual Listen"], date: "2026-10-10"),
                makeConcert(id: "favorite-late", performers: ["Favorite"], date: "2026-12-20"),
                makeConcert(id: "casual-later", performers: ["Casual Listen"], date: "2026-11-01"),
            ],
            profile: profile([
                ArtistSignals(displayName: "Favorite", topRanks: [.lastMonth: 1]),
                ArtistSignals(displayName: "Casual Listen", playlistSongs: 3),
            ]),
            favoriteGenres: []
        )
        // The casual listen's two shows become one group, placed by its best show.
        #expect(results.recommended.map(\.id) == ["favorite-late", "casual-early"])
        #expect(results.recommended.last?.concerts.map(\.id) == ["casual-early", "casual-later"])
    }

    @Test func emptySectionsAreLeftOut() {
        let results = ConcertFinder.organize(
            [makeConcert(id: "genre", performers: ["Someone New"], genreIDs: ["pop"])],
            profile: [:], favoriteGenres: [pop, rnb]
        )
        #expect(results.recommended.isEmpty)
        #expect(results.genreSections.map(\.genre) == [pop])
        #expect(!results.isEmpty)
    }

    @Test func genreSectionsAreCapped() {
        let concerts = (0..<25).map { makeConcert(id: "show\($0)", performers: ["Band \($0)"], genreIDs: ["pop"]) }
        let results = ConcertFinder.organize(concerts, profile: [:], favoriteGenres: [pop])
        #expect(results.genreSections.first?.groups.count == ConcertFinder.artistsPerGenre)
    }

    @Test func prefersTheSubGenreUnlessItIsAPlaceholder() {
        let specific = ClassificationDTO(genre: NamedDTO(id: "rock", name: "Rock"), subGenre: NamedDTO(id: "alt", name: "Alternative Rock"))
        #expect(specific.mostSpecificGenre == altRock)
        let vague = ClassificationDTO(genre: NamedDTO(id: "pop", name: "Pop"), subGenre: NamedDTO(id: "x", name: "Other"))
        #expect(vague.mostSpecificGenre == pop)
        let unknown = ClassificationDTO(genre: NamedDTO(id: "u", name: "Undefined"))
        #expect(unknown.mostSpecificGenre == nil)
    }
}

struct SpotifyArtistListTests {
    private func artist(_ id: String) -> Artist {
        Artist(id: id, name: "Artist \(id)", genres: [], imageURL: nil)
    }

    @Test func mergingKeepsListeningOrderAndDropsDuplicates() {
        let merged = SpotifyAPI.mergedWithoutDuplicates([
            [artist("a"), artist("b")],
            [artist("b"), artist("c")],
            [artist("a"), artist("d")],
        ])
        #expect(merged.map(\.id) == ["a", "b", "c", "d"])
    }

    @Test func decodesFollowedArtistsWithCursor() throws {
        let json = #"{"artists": {"items": [{"id": "f1", "name": "Followed"}], "cursors": {"after": "f1"}, "total": 2}}"#
        let response = try JSONDecoder().decode(FollowedArtistsResponse.self, from: Data(json.utf8))
        #expect(response.artists.items.map(\.id) == ["f1"])
        #expect(response.artists.cursors?.after == "f1")
    }

    @Test func loginsMissingANewPermissionNeedToLogInAgain() {
        let expiry = Date.now.addingTimeInterval(3600)
        func tokens(scope: String?) -> SpotifyTokens {
            SpotifyTokens(accessToken: "a", refreshToken: "r", expiresAt: expiry, scope: scope)
        }
        #expect(!tokens(scope: nil).hasAllRequiredScopes)
        #expect(!tokens(scope: "user-top-read user-follow-read").hasAllRequiredScopes)
        // Spotify may list granted permissions in any order.
        let everyPermission = SpotifyConfig.scopes.split(separator: " ").reversed().joined(separator: " ")
        #expect(tokens(scope: everyPermission).hasAllRequiredScopes)
    }
}

struct EventPagingTests {
    private let start = ISO8601DateFormatter().date(from: "2026-10-01T00:00:00Z")!
    private let end = ISO8601DateFormatter().date(from: "2026-12-30T00:00:00Z")!

    @Test func fetchesEveryPageOfASmallSearch() async throws {
        var requestedPages: [Int] = []
        let concerts = try await ConcertFinder.allEvents(from: start, to: end) { _, _, page in
            requestedPages.append(page)
            let count = page < 2 ? 200 : 50
            return EventPage(concerts: (0..<count).map { makeConcert(id: "p\(page)-\($0)") }, totalMatching: 450)
        }
        #expect(requestedPages.sorted() == [0, 1, 2])
        #expect(concerts.count == 450)
    }

    @Test func splitsBusyDateRangesSoNothingIsCutOff() async throws {
        // Pretend the full range has 1,400 events, evenly spread, but Ticketmaster stops at 1,000.
        let eventsPerDay = 1400.0 / end.timeIntervalSince(start) * 86400
        var largestRequestedRange = 0
        let concerts = try await ConcertFinder.allEvents(from: start, to: end) { rangeStart, rangeEnd, page in
            let total = Int((rangeEnd.timeIntervalSince(rangeStart) / 86400 * eventsPerDay).rounded())
            largestRequestedRange = max(largestRequestedRange, total)
            let onThisPage = max(0, min(TicketmasterAPI.pageSize, min(total, ConcertFinder.maxResultsPerSearch) - page * TicketmasterAPI.pageSize))
            return EventPage(
                concerts: (0..<onThisPage).map { makeConcert(id: "\(rangeStart.timeIntervalSince1970)-\(page)-\($0)") },
                totalMatching: total
            )
        }
        #expect(concerts.count == 1400)
        #expect(largestRequestedRange == 1400)
    }
}

struct ParallelRequestTests {
    /// Tracks how many requests are running at once.
    private final class InFlight {
        var now = 0
        var most = 0
    }

    @Test func returnsResultsInOrderWithoutRunningTooManyAtOnce() async throws {
        let inFlight = InFlight()
        // Later items finish sooner, so results arrive out of order.
        let results = try await concurrentMap(Array(0..<12), maxAtOnce: 4) { number in
            inFlight.now += 1
            inFlight.most = max(inFlight.most, inFlight.now)
            try await Task.sleep(for: .milliseconds(5 * (12 - number)))
            inFlight.now -= 1
            return number * 10
        }
        #expect(results == (0..<12).map { $0 * 10 })
        #expect(inFlight.most == 4)
    }

    @Test func pacerSpacesOutRequestsMadeTogether() async throws {
        let pacer = RequestPacer(interval: .milliseconds(50))
        let start = ContinuousClock.now
        _ = try await concurrentMap(Array(0..<4), maxAtOnce: 4) { _ in try await pacer.waitForTurn() }
        // Four requests at once: the last waits for three intervals.
        #expect(ContinuousClock.now - start >= .milliseconds(150))
    }
}

struct SpotifyLibraryDecodingTests {
    @Test func spotifyListsTheMainArtistFirst() throws {
        let json = #"{"items": [{"artists": [{"name": "SZA"}, {"name": "Kendrick Lamar"}]}, {"name": "No artists"}]}"#
        let page = try JSONDecoder().decode(TopTracksResponse.self, from: Data(json.utf8))
        #expect(page.items.map(\.mainArtistName) == ["SZA", nil])
    }

    @Test func aLikedSongOnlyCountsForItsMainArtist() throws {
        let json = #"{"added_at": "2026-10-01T12:00:00Z", "track": {"name": "All The Stars", "artists": [{"name": "Kendrick Lamar"}, {"name": "SZA"}]}}"#
        let item = try JSONDecoder().decode(SavedTracksResponse.Item.self, from: Data(json.utf8))
        var profile = ListeningProfile()

        profile.addLikedSong(item, recentCutoff: .distantPast)

        let main = try #require(profile[ArtistName.normalized("Kendrick Lamar")])
        #expect(main.likedSongs == 1)
        #expect(main.recentlyLikedSongs == 1)
        #expect(main.likedSongTitles.count == 1)
        // SZA is featured: the song is listed under her, but counts for nothing.
        let featured = try #require(profile[ArtistName.normalized("SZA")])
        #expect(featured.likedSongs == 0)
        #expect(ListeningScore.score(featured) == 0)
    }

    @Test func aLikedSongIsListedUnderItsFeaturedArtistsWithTheMainArtist() throws {
        let json = #"{"track": {"name": "All The Stars", "artists": [{"name": "Kendrick Lamar"}, {"name": "SZA"}]}}"#
        let item = try JSONDecoder().decode(SavedTracksResponse.Item.self, from: Data(json.utf8))
        var profile = ListeningProfile()

        profile.addLikedSong(item, recentCutoff: .distantPast)

        #expect(profile[ArtistName.normalized("Kendrick Lamar")]?.songsYouLiked == [LikedSong(title: "All The Stars")])
        #expect(profile[ArtistName.normalized("SZA")]?.songsYouLiked == [LikedSong(title: "All The Stars", featuredOnSongBy: "Kendrick Lamar")])
    }

    @Test func likedSongNamesAreListedNewestFirstWithoutRepeats() throws {
        // Spotify returns liked songs newest first; a remaster of a liked song is the same song.
        let titles = ["Motion Sickness", "Kyoto", "Kyoto - 2023 Remaster", "Garden Song"]
        var profile = ListeningProfile()
        for title in titles {
            let json = #"{"track": {"name": "\#(title)", "artists": [{"name": "Phoebe Bridgers"}]}}"#
            let item = try JSONDecoder().decode(SavedTracksResponse.Item.self, from: Data(json.utf8))
            profile.addLikedSong(item, recentCutoff: .distantPast)
        }

        let phoebe = try #require(profile[ArtistName.normalized("Phoebe Bridgers")])
        #expect(phoebe.songsYouLiked.map(\.title) == ["Motion Sickness", "Kyoto", "Garden Song"])
    }

    @Test func aShowByAFeaturedArtistIsNotRecommendedFromALikedSong() throws {
        let json = #"{"track": {"name": "Collab", "artists": [{"name": "Main Star"}, {"name": "Featured Guest"}]}}"#
        let item = try JSONDecoder().decode(SavedTracksResponse.Item.self, from: Data(json.utf8))
        var profile = ListeningProfile()
        profile.addLikedSong(item, recentCutoff: .distantPast)

        let guestShow = makeConcert(id: "guest", performers: ["Featured Guest"])
        let mainShow = makeConcert(id: "main", performers: ["Main Star"])

        #expect(ListeningScore.recommendation(for: guestShow, profile: profile) == nil)
        #expect(ListeningScore.recommendation(for: mainShow, profile: profile) != nil)
    }

    @Test func aFeaturedArtistYouFollowIsStillRecommended() throws {
        let json = #"{"track": {"name": "Collab", "artists": [{"name": "Main Star"}, {"name": "Featured Guest"}]}}"#
        let item = try JSONDecoder().decode(SavedTracksResponse.Item.self, from: Data(json.utf8))
        var profile = ListeningProfile()
        profile.update("Featured Guest") { $0.isFollowed = true }
        profile.addLikedSong(item, recentCutoff: .distantPast)

        let guestShow = makeConcert(id: "guest", performers: ["Featured Guest"])

        #expect(ListeningScore.recommendation(for: guestShow, profile: profile) != nil)
    }

    @Test func readsArtistsFromLikedSongs() throws {
        let json = #"{"items": [{"track": {"artists": [{"name": "SZA"}, {"name": "Kendrick Lamar"}]}}, {"track": null}], "next": null}"#
        let page = try JSONDecoder().decode(SavedTracksResponse.self, from: Data(json.utf8))
        #expect(page.items.flatMap { $0.track?.artists?.map(\.name) ?? [] } == ["SZA", "Kendrick Lamar"])
        #expect(page.next == nil)
    }

    @Test func readsPlaylistItemsInTheOldAndNewFormats() throws {
        let json = #"{"items": [{"item": {"artists": [{"name": "New Format"}]}}, {"track": {"artists": [{"name": "Old Format"}]}}, {"item": {"name": "A podcast episode"}}], "next": "https://api.spotify.com/v1/playlists/p/items?offset=100"}"#
        let page = try JSONDecoder().decode(PlaylistItemsResponse.self, from: Data(json.utf8))
        #expect(page.items.compactMap(\.mainArtistName) == ["New Format", "Old Format"])
        #expect(page.next != nil)
    }
}

struct ListeningScoreTests {
    @Test func heavyRecentListeningOutranksAFewLikedSongs() {
        let topThisMonth = ArtistSignals(displayName: "A", topRanks: [.lastMonth: 3])
        let fewLikes = ArtistSignals(displayName: "B", likedSongs: 4, playlistSongs: 2)
        #expect(ListeningScore.score(topThisMonth) > ListeningScore.score(fewLikes))
    }

    @Test func higherRankScoresMore() {
        #expect(ListeningScore.score(ArtistSignals(displayName: "A", topRanks: [.allTime: 1]))
            > ListeningScore.score(ArtistSignals(displayName: "A", topRanks: [.allTime: 40])))
    }

    @Test func signalsAddUpButLikesAreCapped() {
        let liked = ArtistSignals(displayName: "A", likedSongs: 20)
        let likedAndFollowed = ArtistSignals(displayName: "A", isFollowed: true, likedSongs: 20)
        #expect(ListeningScore.score(likedAndFollowed) > ListeningScore.score(liked))
        #expect(ListeningScore.score(ArtistSignals(displayName: "A", likedSongs: 500)) == ListeningScore.score(liked))
    }

    @Test func reasonUsesTheStrongestSignal() {
        #expect(ListeningScore.reason(ArtistSignals(displayName: "A", topRanks: [.lastMonth: 2, .allTime: 9], likedSongs: 30)) == "#2 in your top artists this month")
        #expect(ListeningScore.reason(ArtistSignals(displayName: "A", likedSongs: 14, recentlyLikedSongs: 3)) == "You liked 3 of their songs in the last 3 months")
        #expect(ListeningScore.reason(ArtistSignals(displayName: "A", likedSongs: 1)) == "You've liked 1 of their songs")
        #expect(ListeningScore.reason(ArtistSignals(displayName: "A", playlistSongs: 6)) == "In your playlists 6 times")
        #expect(ListeningScore.reason(ArtistSignals(displayName: "A", isFollowed: true)) == "You follow them")
    }

    @Test func headlinerCountsFullyAndOpenerCountsHalf() throws {
        let fan = ArtistSignals(displayName: "Muna", likedSongs: 10)
        let profile: ListeningProfile = [ArtistName.normalized("Muna"): fan]
        let headlining = try #require(ListeningScore.recommendation(for: makeConcert(id: "1", performers: ["Muna"]), profile: profile))
        let opening = try #require(ListeningScore.recommendation(for: makeConcert(id: "2", performers: ["Big Star", "MUNA"]), profile: profile))
        #expect(opening.score == headlining.score * ListeningScore.openerFactor)
        #expect(headlining.reason == "Muna · You've liked 10 of their songs")
        #expect(opening.reason == "Opening: Muna · You've liked 10 of their songs")
    }

    @Test func coHeadlinerNamedInTheTitleCountsFully() throws {
        // Regression: "Knocked Loose & Denzel Curry" used to count Denzel Curry as an opener.
        let profile: ListeningProfile = [ArtistName.normalized("Denzel Curry"): ArtistSignals(displayName: "Denzel Curry", likedSongs: 5)]
        let show = makeConcert(id: "1", performers: ["Knocked Loose", "Denzel Curry"])
        let coHeadlined = Concert(
            id: show.id, name: "Knocked Loose & Denzel Curry", performerNames: show.performerNames, genreIDs: [],
            localDate: show.localDate, localTime: nil, venueName: nil, cityName: nil, priceRange: nil, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false
        )
        let recommendation = try #require(ListeningScore.recommendation(for: coHeadlined, profile: profile))
        #expect(recommendation.score == ListeningScore.score(profile.values.first!))
        #expect(!recommendation.reason.hasPrefix("Opening"))
    }

    @Test func showsWithNoArtistYouListenToAreNotRecommended() {
        #expect(ListeningScore.recommendation(for: makeConcert(id: "1", performers: ["Stranger"]), profile: [:]) == nil)
    }

    @Test func savedProfilesSurviveARestart() throws {
        let defaults = try #require(UserDefaults(suiteName: "LibraryProfileCacheTests"))
        defaults.removePersistentDomain(forName: "LibraryProfileCacheTests")
        var profile = ListeningProfile()
        profile.update("SZA") { $0.likedSongs = 12; $0.topRanks[.lastMonth] = 1 }
        LibraryProfileCache(defaults: defaults).store(profile)
        #expect(LibraryProfileCache(defaults: defaults).profile() == profile)
        // Older than a day: read the library again.
        #expect(LibraryProfileCache(defaults: defaults).profile(now: .now.addingTimeInterval(2 * 24 * 60 * 60)) == nil)
    }
}

struct ConcertGroupTests {
    private let english = Locale(identifier: "en_US")

    @Test func showsByTheSameHeadlinerBecomeOneGroupInDateOrder() {
        let groups = ConcertGroup.grouping([
            makeConcert(id: "hs2", performers: ["HARRY STYLES", "The Womack Sisters"], date: "2027-05-29"),
            makeConcert(id: "raye", performers: ["RAYE"], date: "2026-12-07"),
            makeConcert(id: "hs1", performers: ["Harry Styles"], date: "2027-05-28"),
        ], reasons: ["hs2": "Harry Styles · In your playlists 19 times"])
        #expect(groups.map { $0.concerts.map(\.id) } == [["hs1", "hs2"], ["raye"]])
        #expect(groups.first?.title == "Harry Styles")
        #expect(groups.first?.reason == "Harry Styles · In your playlists 19 times")
        #expect(groups.last?.title == "Show raye")
    }

    @Test func dateRangeReadsNaturally() {
        #expect(ConcertGroup.dateRangeText(from: "2026-10-13", to: "2026-10-15", locale: english) == "Oct 13 – 15")
        #expect(ConcertGroup.dateRangeText(from: "2026-11-30", to: "2026-12-02", locale: english) == "Nov 30 – Dec 2")
        #expect(ConcertGroup.dateRangeText(from: "2026-12-30", to: "2027-01-02", locale: english) == "Dec 30, 2026 – Jan 2, 2027")
        #expect(ConcertGroup.dateRangeText(from: "2026-10-13", to: "2026-10-13", locale: english) == "Oct 13")
    }

    @Test func summaryCombinesPricesAndVenues() {
        let group = ConcertGroup(concerts: [
            Concert(id: "a", name: "A", performerNames: ["X"], genreIDs: [], localDate: "2026-11-24", localTime: nil,
                    venueName: "United Center", cityName: "Chicago, IL",
                    priceRange: PriceRange(min: 60, max: 150, currencyCode: "USD"), genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false),
            Concert(id: "b", name: "B", performerNames: ["X"], genreIDs: [], localDate: "2026-11-25", localTime: nil,
                    venueName: "United Center", cityName: "Chicago, IL",
                    priceRange: PriceRange(min: 45, max: 120, currencyCode: "USD"), genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false),
        ], reason: nil)
        #expect(group.priceRange == PriceRange(min: 45, max: 150, currencyCode: "USD"))
        #expect(group.locationText == "United Center · Chicago, IL")
    }
}

struct RevisitTests {
    private let now = ISO8601DateFormatter().date(from: "2026-10-08T12:00:00Z")!
    private var twoYearsAgo: Date { Calendar.current.date(byAdding: .year, value: -2, to: now)! }
    private var lastMonth: Date { Calendar.current.date(byAdding: .month, value: -1, to: now)! }

    @Test func allTimeFavoriteYouStoppedPlayingIsARevisit() {
        #expect(ListeningScore.isRevisit(ArtistSignals(displayName: "A", topRanks: [.allTime: 5]), now: now))
        #expect(!ListeningScore.isRevisit(ArtistSignals(displayName: "A", topRanks: [.allTime: 5, .lastSixMonths: 30]), now: now))
        #expect(!ListeningScore.isRevisit(ArtistSignals(displayName: "A", topRanks: [.lastMonth: 2]), now: now))
    }

    @Test func oldLikedSongsMakeARevisitOnlyIfThereAreSeveral() {
        #expect(ListeningScore.isRevisit(ArtistSignals(displayName: "A", likedSongs: 3, lastLikedAt: twoYearsAgo), now: now))
        #expect(!ListeningScore.isRevisit(ArtistSignals(displayName: "A", likedSongs: 2, lastLikedAt: twoYearsAgo), now: now))
        #expect(!ListeningScore.isRevisit(ArtistSignals(displayName: "A", likedSongs: 8, lastLikedAt: lastMonth), now: now))
        #expect(!ListeningScore.isRevisit(ArtistSignals(displayName: "A", playlistSongs: 10), now: now))
    }

    @Test func revisitShowsGetTheirOwnSectionAndReason() {
        let profile: ListeningProfile = [
            ArtistName.normalized("Old Favorite"): ArtistSignals(displayName: "Old Favorite", topRanks: [.allTime: 4]),
            ArtistName.normalized("Old Likes"): ArtistSignals(displayName: "Old Likes", likedSongs: 8, lastLikedAt: twoYearsAgo),
            ArtistName.normalized("Current"): ArtistSignals(displayName: "Current", topRanks: [.lastMonth: 1]),
        ]
        let results = ConcertFinder.organize(
            [
                makeConcert(id: "old", performers: ["Old Favorite"]),
                makeConcert(id: "likes", performers: ["Old Likes"]),
                makeConcert(id: "now", performers: ["Current"]),
            ],
            profile: profile, favoriteGenres: [], now: now
        )
        #expect(results.recommended.map(\.id) == ["now"])
        #expect(Set(results.revisit.map(\.id)) == ["old", "likes"])
        #expect(results.revisit.first { $0.id == "old" }?.reason == "Old Favorite · #4 all-time, but not in your recent top artists")
        #expect(results.revisit.first { $0.id == "likes" }?.reason == "Old Likes · You liked 8 of their songs over a year ago")
    }
}

struct SearchAreaTests {
    private let champaign = SearchPlace(name: "Champaign, IL", latitude: 40.1164, longitude: -88.2434)

    private func query(_ preferences: SearchPreferences) -> [String: String] {
        Dictionary(uniqueKeysWithValues: TicketmasterAPI.areaQuery(for: preferences).map { ($0.name, $0.value ?? "") })
    }

    @Test func geohashMatchesTheKnownExample() {
        // Standard example from the geohash reference (Wikipedia).
        #expect(Geohash.encode(latitude: 57.64911, longitude: 10.40744, precision: 11) == "u4pruydqqvj")
    }

    @Test func usStatesAreSentAsStateAndCountryFilters() {
        var preferences = SearchPreferences.makeDefault()
        preferences.stateCodes = ["IL", "IN"]
        #expect(query(preferences) == ["stateCode": "IL,IN", "countryCode": "US"])
    }

    @Test func otherCountriesIgnoreLeftoverStates() {
        var preferences = SearchPreferences.makeDefault()
        preferences.stateCodes = ["IL"]
        preferences.countryCode = "GB"
        #expect(query(preferences) == ["countryCode": "GB"])
    }

    @Test func nearAPlaceSearchesARadiusAroundIt() {
        var preferences = SearchPreferences.makeDefault()
        preferences.searchArea = .nearPlace
        #expect(!preferences.hasSearchArea)
        #expect(preferences.areaSummary == "No place chosen")

        preferences.place = champaign
        preferences.radiusMiles = 40
        #expect(preferences.hasSearchArea)
        #expect(preferences.areaSummary == "Within 40 mi of Champaign, IL")
        #expect(query(preferences) == [
            "geoPoint": Geohash.encode(latitude: champaign.latitude, longitude: champaign.longitude),
            "radius": "40",
            "unit": "miles",
        ])
    }

    @Test func typedDistanceStaysWithinLimits() {
        #expect(SearchPreferences.wholeNumber(fromTypedText: "35 mi", within: SearchPreferences.radiusLimit) == 35)
        #expect(SearchPreferences.wholeNumber(fromTypedText: "9000", within: SearchPreferences.radiusLimit) == SearchPreferences.radiusLimit.upperBound)
    }
}

struct StateMapTests {
    private let outlines = USStateOutlines.bundled

    @Test func everyStateHasAnOutline() {
        #expect(Set(outlines.shapes.map(\.stateCode)) == Set(USState.all.map(\.code)))
    }

    @Test func tappingAPointFindsTheRightState() {
        #expect(outlines.stateCode(at: .init(latitude: 40.11, longitude: -88.24)) == "IL")   // Champaign
        #expect(outlines.stateCode(at: .init(latitude: 39.77, longitude: -86.16)) == "IN")   // Indianapolis
        // Outlines are simplified, so coastal points like Honolulu can fall just outside; use inland ones.
        #expect(outlines.stateCode(at: .init(latitude: 21.47, longitude: -157.98)) == "HI")  // central Oahu
        #expect(outlines.stateCode(at: .init(latitude: 61.22, longitude: -149.90)) == "AK")  // Anchorage
    }

    @Test func tappingTheOceanFindsNoState() {
        #expect(outlines.stateCode(at: .init(latitude: 30, longitude: -140)) == nil)
    }

    @Test func tappingAStateTogglesIt() {
        #expect(USState.toggling("IN", in: ["IL", "WI"]) == ["IL", "IN", "WI"])
        #expect(USState.toggling("IL", in: ["IL", "IN"]) == ["IN"])
    }
}

struct SetlistTests {
    private func page(_ json: String) throws -> SetlistSearchResponse {
        try JSONDecoder().decode(SetlistSearchResponse.self, from: Data(json.utf8))
    }

    @Test func picksTheNewestShowWithSongsByThatExactArtist() throws {
        let response = try page("""
        {"setlist": [
            {"eventDate": "20-11-2026", "artist": {"name": "Phoebe Bridgers"}, "sets": {"set": []}},
            {"eventDate": "04-10-2026", "artist": {"name": "Phoebe Bridgers"},
             "venue": {"name": "Red Rocks", "city": {"name": "Morrison", "stateCode": "CO"}}, "tour": {"name": "Reunion Tour"},
             "sets": {"set": [{"song": [{"name": "Intro", "tape": true}, {"name": "Motion Sickness"}]}, {"encore": 1, "song": [{"name": "I Know the End"}]}]}},
            {"eventDate": "01-10-2026", "artist": {"name": "Phoebe Bridgers"}, "sets": {"set": [{"song": [{"name": "Kyoto"}]}]}},
            {"eventDate": "10-10-2026", "artist": {"name": "Phoebe Bridgers Tribute"}, "sets": {"set": [{"song": [{"name": "Kyoto"}]}]}}
        ]}
        """)
        let setlist = try #require(SetlistFMAPI.latest(from: response, forArtistNamed: "phoebe bridgers"))
        #expect(setlist.songs == ["Motion Sickness", "I Know the End"])
        #expect(setlist.placeText == "Red Rocks · Morrison, CO")
        #expect(setlist.tourName == "Reunion Tour")
    }

    @Test func noSetlistWhenNoneListSongs() throws {
        let response = try page(#"{"setlist": [{"eventDate": "20-11-2026", "artist": {"name": "New Band"}}]}"#)
        #expect(SetlistFMAPI.latest(from: response, forArtistNamed: "New Band") == nil)
        #expect(SetlistFMAPI.latest(from: try page("{}"), forArtistNamed: "New Band") == nil)
    }

    @Test func songTitlesMatchAcrossSpotifyAndSetlistStyles() {
        #expect(SongTitle.normalized("Kyoto - 2023 Remaster") == SongTitle.normalized("Kyoto"))
        #expect(SongTitle.normalized("Garden Song (feat. Someone)") == SongTitle.normalized("garden song"))
        #expect(SongTitle.normalized("Don’t Stop") == SongTitle.normalized("Don't Stop"))
        #expect(SongTitle.normalized("Kyoto") != SongTitle.normalized("Motion Sickness"))
    }

    @Test func likedSongTitlesAreKeptFromLikedSongs() throws {
        var profile = ListeningProfile()
        profile.update("Phoebe Bridgers") { $0.likedSongTitles.insert(SongTitle.normalized("Kyoto - Remastered")) }
        let liked = try #require(profile[ArtistName.normalized("Phoebe Bridgers")]?.likedSongTitles)
        #expect(liked.contains(SongTitle.normalized("Kyoto")))
    }
}

struct SavedShowsTests {
    private func freshStore(_ name: String) throws -> (SavedShowsStore, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (SavedShowsStore(defaults: defaults), defaults)
    }

    /// Noon UTC is still October 9 in almost every time zone, so "today" is the same wherever tests run.
    private let now = ISO8601DateFormatter().date(from: "2026-10-09T12:00:00Z")!

    @Test func markingAShowSavesItAndTappingAgainUnsaves() throws {
        let (store, _) = try freshStore("SavedShows.toggle")
        let selection = ConcertSelection(concert: makeConcert(id: "a"), reason: "Muna · You follow them")
        store.setStatus(.interested, for: selection)
        #expect(store.status(of: "a") == .interested)
        store.setStatus(.going, for: selection)
        #expect(store.status(of: "a") == .going)
        #expect(store.shows.count == 1)
        store.setStatus(nil, for: selection)
        #expect(store.status(of: "a") == nil)
        #expect(store.shows.isEmpty)
    }

    @Test func savedShowsSurviveARestart() throws {
        let (store, defaults) = try freshStore("SavedShows.restart")
        let concert = Concert(
            id: "b", name: "Harry Styles", performerNames: ["Harry Styles"], genreIDs: ["pop"],
            localDate: "2027-05-28", localTime: "19:00:00", venueName: "Soldier Field", cityName: "Chicago, IL",
            venueAddress: "1410 Special Olympics Dr, Chicago, IL 60605", venueLatitude: 41.86, venueLongitude: -87.61,
            priceRange: PriceRange(min: 89, max: 450, currencyCode: "USD"), genre: "Pop",
            imageURL: URL(string: "https://example.com/h.jpg"), ticketURL: URL(string: "https://ticketmaster.com/e/b"), isCancelled: false
        )
        store.setStatus(.going, for: ConcertSelection(concert: concert, reason: "Harry Styles · In your playlists 19 times"))

        let reopened = SavedShowsStore(defaults: defaults)
        #expect(reopened.shows == [SavedShow(concert: concert, status: .going, reason: "Harry Styles · In your playlists 19 times")])
    }

    @Test func whatYouPaidIsKeptAfterARestartAndHiddenWhenYouStopGoing() throws {
        let (store, defaults) = try freshStore("SavedShows.paid")
        let selection = ConcertSelection(concert: makeConcert(id: "a"), reason: nil)
        store.setStatus(.going, for: selection)
        store.setPaidPrice(120.5, for: "a")
        #expect(SavedShowsStore(defaults: defaults).paidPrice(of: "a") == 120.5)
        store.setStatus(.interested, for: selection)
        #expect(store.paidPrice(of: "a") == nil)
    }

    /// Found by the second break-it run: Going, then Interested, then Going again lost
    /// what the user paid. Removing the show still forgets it.
    @Test func switchingBackToGoingBringsBackWhatYouPaid() throws {
        let (store, defaults) = try freshStore("SavedShows.paidBack")
        let selection = ConcertSelection(concert: makeConcert(id: "a"), reason: nil)
        store.setStatus(.going, for: selection)
        store.setPaidPrice(85, for: "a")
        store.setStatus(.interested, for: selection)
        #expect(SavedShowsStore(defaults: defaults).paidPrice(of: "a") == nil)
        store.setStatus(.going, for: selection)
        #expect(store.paidPrice(of: "a") == 85)
        store.setStatus(nil, for: selection)
        store.setStatus(.going, for: selection)
        #expect(store.paidPrice(of: "a") == nil)
    }

    /// Found by the second break-it run: My Shows kept an artist's rank from the day the
    /// show was saved. Shows a search doesn't find keep the reason they had.
    @Test func savedShowsTakeTheirReasonFromTheLatestSearch() throws {
        let (store, defaults) = try freshStore("SavedShows.reasons")
        let found = makeConcert(id: "found")
        store.setStatus(.going, for: ConcertSelection(concert: found, reason: "#35 in your top artists"))
        store.setStatus(.interested, for: ConcertSelection(concert: makeConcert(id: "missing"), reason: "#5 in your top artists"))
        store.setPaidPrice(85, for: "found")

        store.refresh(from: ConcertResults(
            recommended: [ConcertGroup(concerts: [found], reason: "#43 in your top artists")], revisit: [], genreSections: []
        ))

        let reopened = SavedShowsStore(defaults: defaults)
        #expect(reopened.shows.first { $0.id == "found" }?.reason == "#43 in your top artists")
        #expect(reopened.shows.first { $0.id == "missing" }?.reason == "#5 in your top artists")
        #expect(reopened.paidPrice(of: "found") == 85)
    }

    /// Found by the second break-it run: Ticketmaster's "Keenan Trevon’s Flowers" showed as
    /// "TREVONÂS", its apostrophe's bytes read one per character.
    @Test func garbledNamesAreRepairedAndGoodNamesLeftAlone() {
        #expect("Keenan Trevon\u{E2}\u{80}\u{99}s Flowers".repairingMisreadUTF8 == "Keenan Trevon’s Flowers")
        #expect("Beyoncé".repairingMisreadUTF8 == "Beyoncé")
        #expect("Rüfüs Du Sol".repairingMisreadUTF8 == "Rüfüs Du Sol")
        #expect("Sigur Rós – Live".repairingMisreadUTF8 == "Sigur Rós – Live")
    }

    @Test func savedShowsTakeTheLatestListing() throws {
        let (store, _) = try freshStore("SavedShows.listing")
        store.setStatus(.going, for: ConcertSelection(concert: makeConcert(id: "a"), reason: nil))
        let renamed = makeConcert(id: "a", performers: ["Keenan Trevon’s Flowers"])
        store.refresh(from: ConcertResults(
            recommended: [], revisit: [], genreSections: [GenreRecommendation(genre: MusicGenre(id: "g", name: "R&B"), groups: [ConcertGroup(concerts: [renamed], reason: nil)])]
        ))
        #expect(store.shows.first?.concert == renamed)
    }

    /// Shows saved before the paid price existed still load.
    @Test func showsSavedWithoutAPaidPriceStillLoad() throws {
        let (store, defaults) = try freshStore("SavedShows.oldData")
        store.setStatus(.going, for: ConcertSelection(concert: makeConcert(id: "a"), reason: nil))
        let data = try #require(defaults.data(forKey: "savedShows"))
        #expect(!String(decoding: data, as: UTF8.self).contains("paidPrice"))
        #expect(SavedShowsStore(defaults: defaults).status(of: "a") == .going)
    }

    @Test func readsTypedTicketPrices() {
        #expect(SavedShowsStore.paidPrice(fromTypedText: "120") == 120)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "$85.50") == 85.5)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "1,200") == 1200)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "") == nil)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "0") == nil)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "1.2.3") == nil)
    }

    /// Found by the second break-it run: letters and signs were dropped instead of refused.
    @Test func refusesOddTypedPricesInsteadOfGuessing() {
        #expect(SavedShowsStore.paidPrice(fromTypedText: "12abc34") == nil)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "-5") == nil)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "abc") == nil)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "45.555") == nil)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "45,50") == 45.5)
        #expect(SavedShowsStore.paidPrice(fromTypedText: " $ 99 ") == 99)
        #expect(SavedShowsStore.paidPrice(fromTypedText: "1,200.50") == 1200.5)
    }

    @Test func upcomingShowsAreSoonestFirstAndPastShowsAreSeparate() throws {
        let (store, _) = try freshStore("SavedShows.sorting")
        for (id, date) in [("later", "2026-12-01"), ("sooner", "2026-10-20"), ("today", "2026-10-09"), ("yesterday", "2026-10-08")] {
            store.setStatus(.going, for: ConcertSelection(concert: makeConcert(id: id, date: date), reason: nil))
        }
        store.setStatus(.interested, for: ConcertSelection(concert: makeConcert(id: "maybe", date: "2026-11-01"), reason: nil))

        #expect(store.upcoming(.going, now: now).map(\.id) == ["today", "sooner", "later"])
        #expect(store.upcoming(.interested, now: now).map(\.id) == ["maybe"])
        #expect(store.past(now: now).map(\.id) == ["yesterday"])
    }

    @Test func removingAShowTakesItOutOfTheList() throws {
        let (store, _) = try freshStore("SavedShows.remove")
        store.setStatus(.going, for: ConcertSelection(concert: makeConcert(id: "a"), reason: nil))
        store.setStatus(.interested, for: ConcertSelection(concert: makeConcert(id: "b"), reason: nil))
        store.remove(store.shows[0])
        #expect(store.shows.map(\.id) == ["b"])
    }
}

struct TicketSiteTests {
    private let show = Concert(
        id: "1", name: "Brent Faiyaz Live: I Spent The Night", performerNames: ["Brent Faiyaz", "Opener"], genreIDs: [],
        localDate: "2026-11-30", localTime: nil, venueName: "United Center", cityName: "Chicago, IL",
        priceRange: nil, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false
    )

    @Test func eachSiteSearchesForTheHeadlinerAndCity() {
        #expect(TicketSite.seatGeek.searchURL(for: show)?.absoluteString == "https://seatgeek.com/search?search=Brent%20Faiyaz%20Chicago")
        #expect(TicketSite.stubHub.searchURL(for: show)?.absoluteString == "https://www.stubhub.com/search?q=Brent%20Faiyaz%20Chicago")
        #expect(TicketSite.vividSeats.searchURL(for: show)?.absoluteString == "https://www.vividseats.com/search?searchTerm=Brent%20Faiyaz%20Chicago")
    }

    @Test func specialCharactersInNamesAreSafelyEncoded() throws {
        let tricky = Concert(
            id: "2", name: "Show", performerNames: ["Simon & Garfunkel"], genreIDs: [], localDate: "2026-12-01",
            localTime: nil, venueName: nil, cityName: nil, priceRange: nil, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false
        )
        let url = try #require(TicketSite.stubHub.searchURL(for: tricky))
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        #expect(query == "Simon & Garfunkel")
        #expect(url.scheme == "https")
    }
}

/// Stands in for iOS's notification center so tests can see what gets scheduled.
private final class FakeNotificationCenter: NotificationScheduling {
    var status: UNAuthorizationStatus
    var grantsPermission: Bool
    private(set) var scheduled: [String: UNNotificationRequest] = [:]
    private(set) var permissionRequests = 0

    init(status: UNAuthorizationStatus = .authorized, grantsPermission: Bool = true) {
        self.status = status
        self.grantsPermission = grantsPermission
    }

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization() async -> Bool {
        permissionRequests += 1
        status = grantsPermission ? .authorized : .denied
        return grantsPermission
    }

    func pendingIdentifiers() async -> [String] { Array(scheduled.keys) }
    func add(_ request: UNNotificationRequest) async throws { scheduled[request.identifier] = request }
    func removePending(withIdentifiers identifiers: [String]) { identifiers.forEach { scheduled[$0] = nil } }
}

struct ReminderTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 9))! }

    private func show(_ id: String, on date: String, status: ShowStatus) -> SavedShow {
        SavedShow(concert: makeConcert(id: id, date: date), status: status, reason: nil)
    }

    @Test func reminderIsAt10AMTheDayBefore() throws {
        let date = try #require(ReminderSchedule.reminderDate(for: makeConcert(id: "a", date: "2026-11-30"), now: now, calendar: calendar))
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        #expect(parts == DateComponents(month: 11, day: 29, hour: 10, minute: 0))
    }

    @Test func noReminderOnceTheDayBeforeHasPassed() {
        // It's 9 AM on Oct 14: a show on the 15th still gets one at 10 AM today; a show today doesn't.
        #expect(ReminderSchedule.reminderDate(for: makeConcert(id: "a", date: "2026-10-15"), now: now, calendar: calendar) != nil)
        #expect(ReminderSchedule.reminderDate(for: makeConcert(id: "b", date: "2026-10-14"), now: now, calendar: calendar) == nil)
        #expect(ReminderSchedule.reminderDate(for: makeConcert(id: "c", date: "not-a-date"), now: now, calendar: calendar) == nil)
    }

    @Test func aPastShowIsNotCalledTooSoonForAReminder() {
        // It's Oct 14: a show today is too soon for a reminder, but one yesterday has already happened.
        #expect(ReminderSchedule.note(for: makeConcert(id: "a", date: "2026-10-14"), now: now, calendar: calendar) == .tooSoon)
        #expect(ReminderSchedule.note(for: makeConcert(id: "b", date: "2026-10-13"), now: now, calendar: calendar) == .showHasPassed)
        #expect(ReminderSchedule.note(for: makeConcert(id: "c", date: "2026-11-30"), now: now, calendar: calendar)
            == .scheduled(ReminderSchedule.reminderDate(for: makeConcert(id: "c", date: "2026-11-30"), now: now, calendar: calendar)!))
    }

    @Test func messageNamesTheHeadlinerTimeAndPlace() {
        let concert = Concert(
            id: "1", name: "Brent Faiyaz Live", performerNames: ["Brent Faiyaz"], genreIDs: [], localDate: "2026-11-30",
            localTime: "20:00:00", venueName: "United Center", cityName: "Chicago, IL", priceRange: nil, genre: nil,
            imageURL: nil, ticketURL: nil, isCancelled: false
        )
        let message = ReminderSchedule.message(for: concert)
        #expect(message.title == "Tomorrow: Brent Faiyaz")
        #expect(message.body.contains("United Center, Chicago, IL"))
        #expect(message.body.hasPrefix("8:00"))
    }

    @Test func onlyUpcomingGoingShowsGetReminders() async {
        let center = FakeNotificationCenter()
        let reminders = ShowReminders(center: center)
        await reminders.sync(with: [
            show("going", on: "2026-11-30", status: .going),
            show("interested", on: "2026-11-30", status: .interested),
            show("too-soon", on: "2026-10-14", status: .going),
        ], now: now)
        #expect(Set(center.scheduled.keys) == [ReminderSchedule.identifier(for: "going")])
    }

    @Test func unmarkingAShowCancelsItsReminder() async {
        let center = FakeNotificationCenter()
        let reminders = ShowReminders(center: center)
        await reminders.sync(with: [show("a", on: "2026-11-30", status: .going)], now: now)
        await reminders.sync(with: [show("a", on: "2026-11-30", status: .interested)], now: now)
        #expect(center.scheduled.isEmpty)
    }

    @Test func asksPermissionOnceAndRespectsNo() async {
        let center = FakeNotificationCenter(status: .notDetermined, grantsPermission: false)
        let reminders = ShowReminders(center: center)
        let shows = [show("a", on: "2026-11-30", status: .going)]
        await reminders.sync(with: shows, now: now)
        await reminders.sync(with: shows, now: now)
        #expect(center.permissionRequests == 1)
        #expect(center.scheduled.isEmpty)
        #expect(reminders.notificationsDenied)
    }

    @Test func noPermissionPromptWithoutGoingShows() async {
        let center = FakeNotificationCenter(status: .notDetermined)
        await ShowReminders(center: center).sync(with: [show("a", on: "2026-11-30", status: .interested)], now: now)
        #expect(center.permissionRequests == 0)
    }
}

struct MoreListeningDataTests {
    @Test func streamingWithoutLikingStillRanksAnArtistHigh() {
        // Plays an artist a lot (top songs this month) but never liked or followed them.
        let streamed = ArtistSignals(displayName: "Jessie Ware", topTrackCounts: [.lastMonth: 4], recentPlays: 6)
        let liked = ArtistSignals(displayName: "Someone", likedSongs: 5)
        #expect(ListeningScore.score(streamed) > ListeningScore.score(liked))
    }

    @Test func anArtistWithTooLittleListeningIsNotRecommended() {
        // Two recent plays could be a shuffle, and they're all this artist has.
        let profile: ListeningProfile = [
            ArtistName.normalized("Shuffled"): ArtistSignals(displayName: "Shuffled", recentPlays: 2),
            ArtistName.normalized("Followed"): ArtistSignals(displayName: "Followed", isFollowed: true),
        ]

        #expect(ListeningScore.recommendation(for: makeConcert(id: "a", performers: ["Shuffled"]), profile: profile) == nil)
        let followed = ListeningScore.recommendation(for: makeConcert(id: "b", performers: ["Followed"]), profile: profile)
        #expect(followed?.reason == "Followed · You follow them")
    }

    @Test func aFewPlaylistSongsAloneDoNotCountAsListening() {
        let concert = makeConcert(id: "a", performers: ["Artist"])
        func recommendation(_ signals: ArtistSignals) -> RecommendedConcert? {
            ListeningScore.recommendation(for: concert, profile: [ArtistName.normalized("Artist"): signals])
        }

        #expect(recommendation(ArtistSignals(displayName: "Artist", playlistSongs: 1)) == nil)
        #expect(recommendation(ArtistSignals(displayName: "Artist", playlistSongs: 2)) == nil)
        #expect(recommendation(ArtistSignals(displayName: "Artist", playlistSongs: 3))?.reason == "Artist · In your playlists 3 times")
    }

    @Test func aPlaylistSongStillAddsToOtherSignals() {
        let liked = ArtistSignals(displayName: "A", likedSongs: 1)
        let likedAndInAPlaylist = ArtistSignals(displayName: "A", likedSongs: 1, playlistSongs: 1)
        #expect(ListeningScore.score(likedAndInAPlaylist) > ListeningScore.score(liked))
    }

    @Test func recentPlaysOnlyCountFromThreePlays() {
        let twoPlays = ArtistSignals(displayName: "A", recentPlays: 2)
        let threePlays = ArtistSignals(displayName: "A", recentPlays: 3)
        #expect(ListeningScore.score(twoPlays) == 0)
        #expect(ListeningScore.score(threePlays) > 0)
        #expect(!ListeningScore.reason(twoPlays).contains("played"))
        #expect(ListeningScore.reason(threePlays) == "You played 3 of their songs in your last 50 plays")
    }

    @Test func newReasonsReadNaturally() {
        #expect(ListeningScore.reason(ArtistSignals(displayName: "A", topTrackCounts: [.lastMonth: 4])) == "4 of your top songs this month")
        #expect(ListeningScore.reason(ArtistSignals(displayName: "A", topTrackCounts: [.allTime: 1])) == "1 of your top songs of all time")
        #expect(ListeningScore.reason(ArtistSignals(displayName: "A", savedAlbums: 2)) == "You saved 2 of their albums")
    }

    @Test func artistsYouStillPlayAreNotRevisits() {
        #expect(ListeningScore.isRevisit(ArtistSignals(displayName: "A", topRanks: [.allTime: 3])))
        #expect(!ListeningScore.isRevisit(ArtistSignals(displayName: "A", topRanks: [.allTime: 3], recentPlays: 4)))
        #expect(!ListeningScore.isRevisit(ArtistSignals(displayName: "A", topRanks: [.allTime: 3], topTrackCounts: [.lastMonth: 1])))
        // Two plays could just be shuffle, so it's still a revisit.
        #expect(ListeningScore.isRevisit(ArtistSignals(displayName: "A", topRanks: [.allTime: 3], recentPlays: 2)))
    }

    @Test func decodesTopSongsRecentPlaysAndSavedAlbums() throws {
        let topTracks = try JSONDecoder().decode(TopTracksResponse.self, from: Data(#"{"items": [{"name": "Begin Again", "artists": [{"name": "Jessie Ware"}]}]}"#.utf8))
        #expect(topTracks.items.first?.artists?.first?.name == "Jessie Ware")

        let recent = try JSONDecoder().decode(RecentlyPlayedResponse.self, from: Data(#"{"items": [{"track": {"name": "Gnarly", "artists": [{"name": "KATSEYE"}]}, "played_at": "2026-10-14T01:00:00Z"}]}"#.utf8))
        #expect(recent.items.first?.track?.artists?.first?.name == "KATSEYE")

        let albums = try JSONDecoder().decode(SavedAlbumsResponse.self, from: Data(#"{"items": [{"added_at": "2025-01-01T00:00:00Z", "album": {"name": "That! Feels Good!", "artists": [{"name": "Jessie Ware"}]}}], "next": null}"#.utf8))
        #expect(albums.items.first?.album?.artists?.first?.name == "Jessie Ware")
        #expect(albums.next == nil)
    }
}

struct ConcertSortTests {
    private func group(_ artist: String, date: String, price: Double?) -> ConcertGroup {
        ConcertGroup(
            concerts: [makeConcert(
                id: artist, performers: [artist], date: date,
                price: price.map { PriceRange(min: $0, max: $0 + 50, currencyCode: "USD") }
            )],
            reason: nil
        )
    }

    /// In best-match order, as the list receives them.
    private var groups: [ConcertGroup] {
        [
            group("Muna", date: "2026-12-01", price: 60),
            group("ABBA", date: "2026-11-01", price: nil),
            group("zeds dead", date: "2026-10-30", price: 35),
            group("Bon Iver", date: "2026-11-15", price: 35),
        ]
    }

    @Test func bestMatchExplainsTheRankingAboveTheRecommendedShows() {
        let results = ConcertResults(recommended: groups, revisit: [], genreSections: [])
        let bestMatch = ConcertListSection.sections(for: results, sortedBy: .bestMatch)
        #expect(bestMatch.first?.subtitle.contains("how much you listen") == true)
        let soonest = ConcertListSection.sections(for: results, sortedBy: .soonest)
        #expect(soonest.first?.subtitle.contains("how much you listen") == false)
    }

    @Test func checkAllPricesGoesThroughUnpricedShowsInListOrderOnce() {
        let unpricedTwice = group("Tyla", date: "2026-11-22", price: nil)
        let results = ConcertResults(
            recommended: groups + [unpricedTwice],
            revisit: [],
            genreSections: [GenreRecommendation(genre: MusicGenre(id: "pop", name: "Pop"), groups: [unpricedTwice])]
        )
        let sections = ConcertListSection.sections(for: results, sortedBy: .soonest)
        // ABBA (Nov 1) is listed before Tyla (Nov 22); priced shows are skipped, and Tyla,
        // listed again under Pop, is checked once.
        #expect(ConcertListSection.unpricedConcerts(in: sections).map(\.id) == ["ABBA", "Tyla"])
    }

    /// Matt: after switching the default site, Check All Prices should offer the shows
    /// priced from other sites again.
    @Test func switchingSitesBringsBackShowsPricedElsewhere() {
        var fromSeatGeek = group("Rhye", date: "2026-12-05", price: nil)
        fromSeatGeek = ConcertGroup(
            concerts: fromSeatGeek.concerts.map { $0.applyingCheckedPrice(CheckedPrice(amount: 24, site: "SeatGeek", checkedOn: .now)) },
            reason: fromSeatGeek.reason
        )
        let results = ConcertResults(recommended: groups + [fromSeatGeek], revisit: [], genreSections: [])
        let sections = ConcertListSection.sections(for: results, sortedBy: .bestMatch)
        #expect(!ConcertListSection.unpricedConcerts(in: sections, recheckingFor: .seatGeek).map(\.id).contains("Rhye"))
        #expect(ConcertListSection.unpricedConcerts(in: sections, recheckingFor: .stubHub).map(\.id).contains("Rhye"))
        // Ticketmaster-priced shows never come back.
        #expect(!ConcertListSection.unpricedConcerts(in: sections, recheckingFor: .stubHub).map(\.id).contains("Muna"))
    }

    @Test func bestMatchKeepsTheRecommendedOrder() {
        #expect(ConcertSort.bestMatch.apply(to: groups).map(\.artistName) == ["Muna", "ABBA", "zeds dead", "Bon Iver"])
    }

    @Test func soonestPutsTheNearestShowFirst() {
        #expect(ConcertSort.soonest.apply(to: groups).map(\.artistName) == ["zeds dead", "ABBA", "Bon Iver", "Muna"])
    }

    @Test func cheapestPutsUnlistedPricesLastAndBreaksTiesByDate() {
        #expect(ConcertSort.cheapest.apply(to: groups).map(\.artistName) == ["zeds dead", "Bon Iver", "Muna", "ABBA"])
    }

    @Test func artistAZIgnoresCapitalization() {
        #expect(ConcertSort.artistAZ.apply(to: groups).map(\.artistName) == ["ABBA", "Bon Iver", "Muna", "zeds dead"])
    }
}

struct ConcertCalendarTests {
    private func group(_ id: String, date: String, reason: String? = nil, time: String? = "20:00:00") -> ConcertGroup {
        ConcertGroup(concerts: [makeConcert(id: id, performers: [id], date: date, time: time)], reason: reason)
    }

    private func results(
        recommended: [ConcertGroup] = [],
        revisit: [ConcertGroup] = [],
        genreGroups: [ConcertGroup] = []
    ) -> ConcertResults {
        ConcertResults(
            recommended: recommended,
            revisit: revisit,
            genreSections: [GenreRecommendation(genre: MusicGenre(id: "pop", name: "Pop"), groups: genreGroups)]
        )
    }

    @Test func starsDatesWithArtistsYouListenTo() {
        let calendar = ConcertCalendar(results: results(
            recommended: [group("Muna", date: "2026-11-05")],
            revisit: [group("Lorde", date: "2026-11-07")],
            genreGroups: [group("Stranger", date: "2026-11-09")]
        ))

        #expect(calendar.daysWithYourArtists == ["2026-11-05", "2026-11-07"])
    }

    @Test func aDateWithOnlyGenreMatchesHasNoStarButStillListsThem() {
        let calendar = ConcertCalendar(results: results(genreGroups: [group("Stranger", date: "2026-11-09")]))

        #expect(calendar.daysWithYourArtists.isEmpty)
        #expect(calendar.day("2026-11-09").yourArtists.isEmpty)
        #expect(calendar.day("2026-11-09").mightLike.map(\.id) == ["Stranger"])
    }

    @Test func listsYourArtistsAndMightLikeSeparatelyOnTheSameDate() {
        let calendar = ConcertCalendar(results: results(
            recommended: [group("Muna", date: "2026-11-05", reason: "You liked 3 songs")],
            genreGroups: [group("Stranger", date: "2026-11-05")]
        ))

        let day = calendar.day("2026-11-05")
        #expect(day.yourArtists.map(\.id) == ["Muna"])
        #expect(day.yourArtists.first?.reason == "You liked 3 songs")
        #expect(day.mightLike.map(\.id) == ["Stranger"])
    }

    @Test func aShowInTwoSectionsAppearsOnceWithYourArtists() {
        let calendar = ConcertCalendar(results: results(
            recommended: [group("Muna", date: "2026-11-05")],
            genreGroups: [group("Muna", date: "2026-11-05")]
        ))

        #expect(calendar.day("2026-11-05").yourArtists.map(\.id) == ["Muna"])
        #expect(calendar.day("2026-11-05").mightLike.isEmpty)
    }

    @Test func everyDateOfAnArtistsTourLandsOnItsOwnDay() {
        let tour = ConcertGroup(
            concerts: [
                makeConcert(id: "night1", performers: ["Muna"], date: "2026-11-05"),
                makeConcert(id: "night2", performers: ["Muna"], date: "2026-11-06"),
            ],
            reason: nil
        )
        let calendar = ConcertCalendar(results: results(recommended: [tour]))

        #expect(calendar.daysWithYourArtists == ["2026-11-05", "2026-11-06"])
        #expect(calendar.day("2026-11-06").yourArtists.map(\.id) == ["night2"])
    }

    @Test func aDayListsItsShowsEarliestFirst() {
        let calendar = ConcertCalendar(results: results(recommended: [
            group("Late", date: "2026-11-05", time: "21:00:00"),
            group("Early", date: "2026-11-05", time: "18:00:00"),
        ]))

        #expect(calendar.day("2026-11-05").yourArtists.map(\.id) == ["Early", "Late"])
    }

    private func goingShow(_ id: String, date: String, reason: String? = nil) -> SavedShow {
        SavedShow(concert: makeConcert(id: id, performers: [id], date: date), status: .going, reason: reason)
    }

    @Test func aShowYoureGoingToMarksItsDateAndIsListedOnce() {
        let calendar = ConcertCalendar(
            results: results(recommended: [group("Muna", date: "2026-11-05")]),
            goingShows: [goingShow("Muna", date: "2026-11-05", reason: "You liked 3 songs")]
        )

        let day = calendar.day("2026-11-05")
        #expect(calendar.daysYouAreGoing == ["2026-11-05"])
        #expect(day.going.map(\.id) == ["Muna"])
        #expect(day.going.first?.reason == "You liked 3 songs")
        #expect(day.yourArtists.isEmpty)
    }

    @Test func aShowYoureGoingToStillAppearsWhenItLeftYourResults() {
        let calendar = ConcertCalendar(
            results: results(),
            goingShows: [goingShow("Muna", date: "2026-11-05")]
        )

        #expect(calendar.daysYouAreGoing == ["2026-11-05"])
        #expect(calendar.day("2026-11-05").going.map(\.id) == ["Muna"])
    }

    @Test func otherShowsOnADateYoureGoingOutStayListed() {
        let calendar = ConcertCalendar(
            results: results(
                recommended: [group("Muna", date: "2026-11-05"), group("Lorde", date: "2026-11-05")],
                genreGroups: [group("Stranger", date: "2026-11-05")]
            ),
            goingShows: [goingShow("Muna", date: "2026-11-05")]
        )

        let day = calendar.day("2026-11-05")
        #expect(day.going.map(\.id) == ["Muna"])
        #expect(day.yourArtists.map(\.id) == ["Lorde"])
        #expect(day.mightLike.map(\.id) == ["Stranger"])
    }

    @Test func aDateWithNoShowsIsEmpty() {
        let calendar = ConcertCalendar(results: results(recommended: [group("Muna", date: "2026-11-05")]))

        #expect(calendar.day("2026-11-06").yourArtists.isEmpty)
        #expect(calendar.day("2026-11-06").mightLike.isEmpty)
    }

    @Test func opensOnTheNextStarredDateOrTodayWhenThereIsNone() {
        let calendar = ConcertCalendar(results: results(recommended: [
            group("Past", date: "2026-11-01"),
            group("Next", date: "2026-11-05"),
            group("Later", date: "2026-12-01"),
        ]))

        #expect(calendar.dayToOpenOn(today: "2026-11-03") == "2026-11-05")
        #expect(calendar.dayToOpenOn(today: "2026-12-02") == "2026-12-02")
    }

    @Test func dateKeysMatchTicketmastersFormat() {
        let components = DateComponents(year: 2026, month: 3, day: 7)

        #expect(ConcertCalendar.dayKey(for: components) == "2026-03-07")
        #expect(ConcertCalendar.components(forDayKey: "2026-03-07") == components)
        #expect(ConcertCalendar.dayKey(for: DateComponents(year: 2026)) == nil)
    }
}

struct TicketStubTests {
    @Test func theStubShowsTheVenuesDateAndTime() throws {
        let stub = try #require(makeConcert(id: "1", date: "2026-11-30", time: "20:00:00").stubDate)
        #expect([stub.month, stub.day, stub.weekday] == ["NOV", "30", "MON"])
        // iOS puts a narrow space before "PM", so only the start is compared.
        #expect(stub.time?.hasPrefix("8:00") == true)
    }

    @Test func aShowWithoutATimeStillGetsADate() throws {
        let stub = try #require(makeConcert(id: "1", date: "2027-04-03", time: nil).stubDate)
        #expect(stub == Concert.StubDate(month: "APR", day: "3", weekday: "SAT", time: nil))
    }
}

struct TicketColorTests {
    @Test func anArtistAlwaysGetsTheSameTicketColor() {
        let first = TicketColor.paletteIndex(forArtist: "Brent Faiyaz")
        #expect(TicketColor.paletteIndex(forArtist: "Brent Faiyaz") == first)
        #expect(TicketColor.paletteIndex(forArtist: "brent faiyaz") == first)
        #expect(TicketColor.palette.indices.contains(first))
    }

    @Test func differentArtistsGetDifferentColors() {
        let artists = ["Brent Faiyaz", "Calvin Harris", "Phillip Phillips", "The Neighbourhood", "Tyla", "Dominic Fike"]
        let colors = Set(artists.map { TicketColor.paletteIndex(forArtist: $0) })
        #expect(colors.count > 1)
    }
}

struct LoadingStageTests {
    @Test func genreCountGoingUpKeepsTheSameAnimation() {
        #expect(LoadingStage.learningGenres(done: 1, total: 50).scene == LoadingStage.learningGenres(done: 2, total: 50).scene)
    }

    @Test func eachStageHasItsOwnAnimation() {
        let stages: [LoadingStage] = [
            .gettingReady, .readingArtists, .readingLibrary,
            .learningGenres(done: 1, total: 2), .findingConcerts(area: "Illinois"), .lookingAhead,
        ]
        #expect(Set(stages.map { $0.scene }).count == stages.count)
    }

    @Test func messagesSayWhereAndHowFar() {
        #expect(LoadingStage.findingConcerts(area: "Illinois").message == "Finding concerts: Illinois…")
        #expect(LoadingStage.learningGenres(done: 3, total: 50).message.hasPrefix("Learning your favorite genres (3 of 50)…"))
    }
}

struct CheckedPriceTests {
    private let ticketmasterPrice = PriceRange(min: 120, max: 300, currencyCode: "USD")

    private func checked(_ amount: Double) -> CheckedPrice {
        CheckedPrice(amount: amount, site: "SeatGeek", checkedOn: .now)
    }

    @Test func readsTheLowestTicketPriceOffThePage() {
        let page = ["Section 101 $1,250.00", "aria price $85 ", "Get in $142", "$5 off your first order"]
        #expect(PriceReader.lowestPrice(in: page) == 85)
    }

    /// Found by the break-it agent: $149.99 was saved as $149, which passed a $149 budget.
    @Test func keepsTheCentsOfAPrice() {
        #expect(PriceReader.lowestPrice(in: ["From $149.99", "$1,250.50"]) == 149.99)
        #expect(149.99.priceText() == "$149.99")
        #expect(150.0.priceText() == "$150")
        #expect(PriceRange(min: 49.5, max: 120, currencyCode: "USD").displayText == "$49.50 – $120")
    }

    @Test func aPageWithNoPricesFindsNothing() {
        #expect(PriceReader.lowestPrice(in: ["Sold out", "See all events"]) == nil)
        #expect(PriceReader.lowestPrice(in: []) == nil)
    }

    @Test func onlyOffersToSaveOnThisShowsOwnPage() {
        let show = makeConcert(id: "a", performers: ["The Neighbourhood"], date: "2026-11-18")
        func page(_ address: String) -> PriceReader.Page { PriceReader.page(URL(string: address), for: show) }
        #expect(page("https://seatgeek.com/the-neighbourhood-tickets/chicago-illinois-united-center-2026-11-18-7-pm/concert/17000000") == .thisShow)
        // The same tour on another night, which a mis-tap on the artist page opened in testing.
        #expect(page("https://seatgeek.com/the-neighbourhood-tickets/inglewood-california-kia-forum-2026-12-04-7-pm/concert/17000001") == .otherShow)
        // A parking pass for the same night, which SeatGeek's search opened in testing.
        #expect(page("https://seatgeek.com/parking-the-neighbourhood-tickets/chicago-illinois-united-center-parking-2026-11-18-7-pm/parking/17000002") == .otherShow)
        #expect(page("https://seatgeek.com/the-neighbourhood-tickets") == .notAShow)
        #expect(page("https://seatgeek.com/search?search=The%20Neighbourhood%20Chicago") == .notAShow)
        #expect(page("https://example.com/the-neighbourhood-tickets/2026-11-18") == .notAShow)
    }

    /// Found by Matt: SeatGeek's search for "Rhye Chicago" jumped to the Jingle Ball.
    @Test func anotherArtistsShowIsNotThisShowEvenOnTheSameNight() {
        let rhye = makeConcert(id: "r", performers: ["Rhye"], date: "2026-12-05")
        let jingleBall = URL(string: "https://seatgeek.com/iheartradio-jingle-ball-tickets/rosemont-illinois-allstate-arena-2026-12-05-7-pm/concert/18621928?oq=Rhye+Chicago")
        #expect(PriceReader.page(jingleBall, for: rhye) == .otherShow)
        #expect(PriceReader.isSearchRedirect(jingleBall))
        #expect(PriceReader.page(URL(string: "https://seatgeek.com/rhye-tickets/chicago-illinois-vic-theatre-2026-12-05-7-30-pm/concert/1"), for: rhye) == .thisShow)
        #expect(!PriceReader.isSearchRedirect(URL(string: "https://seatgeek.com/search?search=Rhye")))
    }

    @Test func accentsInANameStillMatchTheAddress() {
        let show = makeConcert(id: "b", performers: ["Beyoncé"], date: "2026-12-05")
        #expect(PriceReader.page(URL(string: "https://seatgeek.com/beyonce-tickets/chicago-illinois-soldier-field-2026-12-05-7-pm/concert/2"), for: show) == .thisShow)
    }

    /// Found by Matt: SeatGeek lists Ticketmaster's "103.5 Kiss FM's Jingle Ball" as
    /// "iHeartRadio Jingle Ball", so the first search found nothing.
    @Test func searchesEachOfAShowsNamesThenTheHeadlinerAlone() {
        let show = Concert(
            id: "j", name: "Jingle Ball", performerNames: ["103.5 Kiss FM's Jingle Ball", "iHeartRadio Jingle Ball", "Jingle Ball", "Dominic Fike"],
            genreIDs: [], localDate: "2026-12-07", localTime: nil, venueName: "Allstate Arena", cityName: "Rosemont, IL",
            priceRange: nil, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false
        )
        let searches = TicketSite.seatGeek.searchURLs(for: show).compactMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first?.value }
        #expect(searches == [
            "103.5 Kiss FM's Jingle Ball Rosemont", "iHeartRadio Jingle Ball Rosemont", "Jingle Ball Rosemont", "103.5 Kiss FM's Jingle Ball",
        ])
    }

    @Test func aSoloArtistIsSearchedWithTheCityThenAlone() {
        let show = Concert(
            id: "r", name: "Rhye", performerNames: ["Rhye"], genreIDs: [], localDate: "2026-12-05", localTime: nil,
            venueName: "Vic Theatre", cityName: "Chicago, IL", priceRange: nil, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false
        )
        #expect(TicketSite.seatGeek.searchURLs(for: show).map(\.absoluteString) == [
            "https://seatgeek.com/search?search=Rhye%20Chicago", "https://seatgeek.com/search?search=Rhye",
        ])
    }

    @Test func anUnpricedShowTakesTheSavedPrice() {
        let concert = makeConcert(id: "a").applyingCheckedPrice(checked(85))
        #expect(concert.priceRange?.min == 85)
        #expect(concert.priceSource == "SeatGeek")
    }

    @Test func theLowerOfTicketmasterAndTheSavedPriceIsShown() {
        let cheaperOnSeatGeek = makeConcert(id: "a", price: ticketmasterPrice).applyingCheckedPrice(checked(95))
        #expect(cheaperOnSeatGeek.priceRange?.min == 95)
        let cheaperOnTicketmaster = makeConcert(id: "b", price: ticketmasterPrice).applyingCheckedPrice(checked(150))
        #expect(cheaperOnTicketmaster.priceRange == ticketmasterPrice)
        #expect(cheaperOnTicketmaster.priceSource == nil)
    }

    /// A show whose price was never read keeps no price, so its ticket still says "Check prices".
    @Test func aShowWithNoSavedPriceStaysUnpriced() {
        let concert = makeConcert(id: "a").applyingCheckedPrice(nil)
        #expect(concert.priceRange == nil)
        #expect(concert.priceSource == nil)
    }

    @Test func aSavedPriceOverBudgetHidesTheShow() {
        let groups = ConcertGroup.grouping([makeConcert(id: "over"), makeConcert(id: "under"), makeConcert(id: "unchecked")])
        let results = ConcertResults(recommended: groups, revisit: [], genreSections: [])
            .applyingCheckedPrices(["over": checked(400), "under": checked(60)], maxPrice: 150)
        #expect(results.recommended.flatMap(\.concerts).map(\.id) == ["under", "unchecked"])
    }

    @Test func aShowKeptOverBudgetStaysInTheList() {
        let groups = ConcertGroup.grouping([makeConcert(id: "over")])
        let results = ConcertResults(recommended: groups, revisit: [], genreSections: [])
            .applyingCheckedPrices(["over": checked(400)], maxPrice: 150, kept: ["over"])
        #expect(results.recommended.flatMap(\.concerts).map(\.id) == ["over"])
    }

    /// The banner appears only when the saved price hid the show.
    @Test func onlyAnOverBudgetPriceHidesTheShowUntilItIsKept() throws {
        let defaults = try #require(UserDefaults(suiteName: "CheckedPriceTests.hides"))
        defaults.removePersistentDomain(forName: "CheckedPriceTests.hides")
        let store = CheckedPricesStore(defaults: defaults)
        store.save(checked(224), forConcertID: "over")
        store.save(checked(88), forConcertID: "under")
        #expect(store.hides(concertID: "over", maxPrice: 150))
        #expect(!store.hides(concertID: "under", maxPrice: 150))
        #expect(!store.hides(concertID: "over", maxPrice: nil))
        store.keepShowing(concertID: "over", atMaxPrice: 150)
        #expect(!CheckedPricesStore(defaults: defaults).hides(concertID: "over", maxPrice: 150))
    }

    /// Found by the break-it agent: a show kept at a $150 budget still showed at $1.
    @Test func aKeptShowHidesAgainBelowTheBudgetItWasKeptAt() throws {
        let defaults = try #require(UserDefaults(suiteName: "CheckedPriceTests.keptBudget"))
        defaults.removePersistentDomain(forName: "CheckedPriceTests.keptBudget")
        let store = CheckedPricesStore(defaults: defaults)
        store.save(checked(224), forConcertID: "over")
        store.keepShowing(concertID: "over", atMaxPrice: 150)
        #expect(!store.hides(concertID: "over", maxPrice: 200))
        #expect(store.hides(concertID: "over", maxPrice: 1))
        #expect(store.kept(atMaxPrice: 100).isEmpty)
    }

    @Test func listsShowsHiddenByAnOverBudgetPriceUntilKept() {
        let groups = ConcertGroup.grouping([makeConcert(id: "over"), makeConcert(id: "under"), makeConcert(id: "kept")])
        let results = ConcertResults(recommended: groups, revisit: [], genreSections: [])
        let prices = ["over": checked(243), "under": checked(60), "kept": checked(300)]
        let hidden = results.hiddenByCheckedPrices(prices, maxPrice: 150, kept: ["kept"])
        #expect(hidden.map(\.id) == ["over"])
        #expect(hidden.first?.priceRange?.min == 243)
        #expect(results.hiddenByCheckedPrices(prices, maxPrice: nil).isEmpty)
    }

    @Test func aSavedPriceKeepsAShowWhenUnlistedPricesAreOff() {
        let groups = ConcertGroup.grouping([
            makeConcert(id: "seatGeek"),
            makeConcert(id: "noPrice"),
            makeConcert(id: "ticketmaster", price: ticketmasterPrice),
        ])
        let results = ConcertResults(recommended: groups, revisit: [], genreSections: [])
        let shown = results.applyingCheckedPrices(["seatGeek": checked(60)], maxPrice: 150, includeUnpriced: false)
        #expect(Set(shown.recommended.flatMap(\.concerts).map(\.id)) == ["seatGeek", "ticketmaster"])
        // With no prices saved yet, unpriced shows are still left out.
        let noneSaved = results.applyingCheckedPrices([:], maxPrice: 150, includeUnpriced: false)
        #expect(noneSaved.recommended.flatMap(\.concerts).map(\.id) == ["ticketmaster"])
    }

    @Test func savedPricesSurviveARestart() throws {
        let defaults = try #require(UserDefaults(suiteName: "CheckedPriceTests"))
        defaults.removePersistentDomain(forName: "CheckedPriceTests")
        CheckedPricesStore(defaults: defaults).save(checked(85), forConcertID: "a")
        #expect(CheckedPricesStore(defaults: defaults).prices["a"]?.amount == 85)
    }
}

/// Found by the break-it agent: after a filter change the old list stayed up with no
/// sign of loading, and a refresh that finished late could put the old results back.
struct SearchTrackerTests {
    private let oldFilters = SearchPreferences.makeDefault(now: .now, calendar: Calendar(identifier: .gregorian))
    private var newFilters: SearchPreferences {
        var filters = oldFilters
        filters.maxPrice = 1
        return filters
    }

    @Test func aRefreshFinishingAfterAFilterChangeCannotReplaceTheNewResults() {
        var tracker = SearchTracker()
        tracker.show(tracker.start(with: oldFilters))
        let refresh = tracker.start(with: oldFilters)
        let filterChange = tracker.start(with: newFilters)
        tracker.show(filterChange)
        #expect(!tracker.isCurrent(refresh))
        #expect(tracker.shownPreferences == newFilters)
    }

    @Test func newFiltersShowTheLoadingScreenButARefreshKeepsTheList() {
        var tracker = SearchTracker()
        #expect(!tracker.start(with: oldFilters).keepsListOnScreen)
        tracker.show(tracker.start(with: oldFilters))
        #expect(tracker.start(with: oldFilters).keepsListOnScreen)
        #expect(!tracker.start(with: newFilters).keepsListOnScreen)
    }

    @Test func afterAnErrorTryingAgainShowsTheLoadingScreen() {
        var tracker = SearchTracker()
        tracker.show(tracker.start(with: oldFilters))
        tracker.clear()
        #expect(!tracker.start(with: oldFilters).keepsListOnScreen)
    }
}

/// Found by the break-it agent: emptying the max-price box left the old price saved.
struct BlankNumberTests {
    private var filters: SearchPreferences {
        var filters = SearchPreferences.makeDefault()
        filters.maxPrice = 150
        return filters
    }

    @Test func anEmptyPriceBoxStopsApply() {
        #expect(SearchSettingsView.blankNumberMessage(for: filters, maxPriceText: "", radiusText: "25") != nil)
        #expect(SearchSettingsView.blankNumberMessage(for: filters, maxPriceText: "150", radiusText: "25") == nil)
    }

    @Test func anEmptyPriceBoxIsFineWithNoMaxPrice() {
        var noBudget = filters
        noBudget.maxPrice = nil
        #expect(SearchSettingsView.blankNumberMessage(for: noBudget, maxPriceText: "", radiusText: "25") == nil)
    }

    @Test func anEmptyDistanceBoxOnlyMattersNearAPlace() {
        var nearPlace = filters
        nearPlace.searchArea = .nearPlace
        #expect(SearchSettingsView.blankNumberMessage(for: nearPlace, maxPriceText: "150", radiusText: "") != nil)
        #expect(SearchSettingsView.blankNumberMessage(for: filters, maxPriceText: "150", radiusText: "") == nil)
    }
}

struct CollapsedSectionsTests {
    private func freshDefaults(_ name: String) throws -> UserDefaults {
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func aCollapsedSectionStaysCollapsedAfterARelaunch() throws {
        let defaults = try freshDefaults("CollapsedSectionsTests.relaunch")
        CollapsedSections(key: "list", defaults: defaults).toggle("genre-pop")
        let reopened = CollapsedSections(key: "list", defaults: defaults)
        #expect(reopened.isCollapsed("genre-pop"))
        #expect(!reopened.isCollapsed("recommended"))
    }

    @Test func tappingAgainOpensItAndEachScreenKeepsItsOwn() throws {
        let defaults = try freshDefaults("CollapsedSectionsTests.toggle")
        let list = CollapsedSections(key: "list", defaults: defaults)
        list.toggle("Going")
        #expect(!CollapsedSections(key: "myShows", defaults: defaults).isCollapsed("Going"))
        list.toggle("Going")
        #expect(!CollapsedSections(key: "list", defaults: defaults).isCollapsed("Going"))
    }

    @Test func jumpingToAFoldedSectionOpensIt() throws {
        let sections = CollapsedSections(key: "list", defaults: try freshDefaults("CollapsedSectionsTests.jump"))
        sections.toggle("revisit")
        sections.expand("revisit")
        sections.expand("recommended")
        #expect(sections.ids.isEmpty)
    }
}

struct TutorialTests {
    /// The top bar measures its first button before placing it, above the screen.
    @Test func theBookmarkTipMirrorsTheMoreButton() throws {
        let targets: [TutorialStep: CGRect] = [
            .myShows: CGRect(x: -17, y: -14, width: 35, height: 27),
            .more: CGRect(x: 338, y: 66, width: 38, height: 36),
        ]
        let bookmark = try #require(TutorialOverlay.frame(of: .myShows, in: targets, screenWidth: 402))
        #expect(bookmark == CGRect(x: 20, y: 70.5, width: 35, height: 27))
        #expect(TutorialOverlay.frame(of: .more, in: targets, screenWidth: 402) == targets[.more])
    }

    @Test func aBookmarkMeasuredOnScreenIsUsedAsIs() {
        let placed = CGRect(x: 16, y: 66, width: 44, height: 36)
        let targets: [TutorialStep: CGRect] = [.myShows: placed, .more: CGRect(x: 338, y: 66, width: 38, height: 36)]
        #expect(TutorialOverlay.frame(of: .myShows, in: targets, screenWidth: 402) == placed)
    }
}

/// Matt saw the outline around full-width controls run past the phone's edges.
struct TutorialOutlineTests {
    private let screen = CGSize(width: 402, height: 874)

    @Test func aFullWidthTicketsOutlineStaysOnScreen() {
        let outline = TutorialOverlay.outline(around: CGRect(x: 0, y: 253, width: 402, height: 190), in: screen)
        #expect(outline.minX >= 4)
        #expect(outline.maxX <= 398)
    }

    @Test func aSmallButtonKeepsRoomAroundIt() {
        let button = CGRect(x: 300, y: 66, width: 38, height: 36)
        #expect(TutorialOverlay.outline(around: button, in: screen) == button.insetBy(dx: -6, dy: -6))
    }
}

struct PriceLabelTests {
    @Test func ticketmasterPricesSayWhereTheyreFrom() {
        let range = PriceRange(min: 50.65, max: 313.30, currencyCode: "USD")
        #expect(range.fromText(site: nil) == "from $50.65 · Ticketmaster")
        #expect(range.fromText(site: nil, separator: "on") == "from $50.65 on Ticketmaster")
        #expect(PriceRange(min: 24, max: 24, currencyCode: "USD").fromText(site: "SeatGeek") == "from $24 · SeatGeek")
    }
}

/// Addresses seen on StubHub and Vivid Seats while adding them as price sites.
struct OtherPriceSiteTests {
    private func show(_ performer: String, on date: String) -> Concert {
        Concert(
            id: "x", name: performer, performerNames: [performer], genreIDs: [], localDate: date, localTime: nil,
            venueName: nil, cityName: nil, priceRange: nil, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false
        )
    }

    @Test func recognizesThisShowOnStubHub() {
        let page = URL(string: "https://www.stubhub.com/r-b-only-live-allentown-tickets-12-4-2026/event/162116027/?backUrl=%2Fr-b")
        #expect(PriceReader.page(page, for: show("R&B ONLY LIVE", on: "2026-12-04")) == .thisShow)
        #expect(PriceReader.page(page, for: show("R&B ONLY LIVE", on: "2026-12-14")) == .otherShow)
        // A performer's list of shows isn't a show page.
        #expect(PriceReader.page(URL(string: "https://www.stubhub.com/r-b-only-live-tickets/performer/130407472"), for: show("R&B ONLY LIVE", on: "2026-12-04")) == .notAShow)
    }

    @Test func recognizesThisShowOnVividSeatsButNotItsParking() {
        let rnb = show("R&B ONLY LIVE", on: "2026-12-31")
        #expect(PriceReader.page(URL(string: "https://www.vividseats.com/rnb-only-live-tickets-chicago-house-of-blues-chicago-12-31-2026/production/7560857"), for: rnb) == .thisShow)
        #expect(PriceReader.page(URL(string: "https://www.vividseats.com/rnb-only-live-parking-tickets-chicago-house-of-blues-chicago-parking-12-31-2026/production/7560858"), for: rnb) == .otherShow)
        #expect(PriceReader.page(URL(string: "https://www.vividseats.com/search?searchTerm=R%26B"), for: rnb) == .notAShow)
    }

    /// "12-4-2026" sits inside "12-14-2026", so the date is matched with what's around it.
    @Test func aDateIsNotFoundInsideALongerOne() {
        #expect(!PriceReader.page(URL(string: "https://www.stubhub.com/rhye-chicago-tickets-12-14-2026/event/1/"), for: show("Rhye", on: "2026-12-04")).isThisShow)
        #expect(PriceReader.dateInAddress("2026-02-04", on: .vividSeats) == "-2-4-2026/production")
    }

    @Test func checkPricesSearchesTheChosenSite() {
        #expect(TicketSite.stubHub.searchURL(for: show("Rhye", on: "2026-12-05"))?.host() == "www.stubhub.com")
        #expect(TicketSite.vividSeats.searchURL(for: show("Rhye", on: "2026-12-05"))?.host() == "www.vividseats.com")
    }
}

private extension PriceReader.Page {
    var isThisShow: Bool { self == .thisShow }
}

/// Matt: switching sites shouldn't clear prices, just replace them when cheaper.
struct SwitchingPriceSitesTests {
    private func saved(_ amount: Double, on site: TicketSite) -> CheckedPrice {
        CheckedPrice(amount: amount, site: site.rawValue, checkedOn: .now)
    }

    @Test func anotherSiteReplacesAPriceOnlyWhenCheaper() {
        #expect(CheckedPricesStore.shouldReplace(saved(24, on: .seatGeek), with: 20, from: .stubHub))
        #expect(!CheckedPricesStore.shouldReplace(saved(24, on: .seatGeek), with: 715, from: .stubHub))
    }

    @Test func theSameSiteUpdatesItsOwnPriceEitherWay() {
        #expect(CheckedPricesStore.shouldReplace(saved(24, on: .seatGeek), with: 30, from: .seatGeek))
        // Found by the second break-it run: an unchanged price on the same site must still
        // count as a check, or the ticket's age and the reminder go stale.
        #expect(CheckedPricesStore.shouldReplace(saved(24, on: .seatGeek), with: 24, from: .seatGeek))
        #expect(!CheckedPricesStore.shouldReplace(saved(24, on: .seatGeek), with: 24, from: .stubHub))
    }

    @Test func aShowWithNoPriceTakesAnyPrice() {
        #expect(CheckedPricesStore.shouldReplace(nil, with: 715, from: .vividSeats))
    }
}

/// Matt: Check prices stopped on Calvin Harris's page of dates instead of opening his show.
struct ShowLinkTests {
    private let calvin = Concert(
        id: "c", name: "Calvin Harris", performerNames: ["Calvin Harris"], genreIDs: [], localDate: "2026-12-12", localTime: nil,
        venueName: nil, cityName: "Chicago, IL", priceRange: nil, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false
    )

    @Test func picksThisShowFromAnArtistsDates() {
        let links = [
            "https://seatgeek.com/calvin-harris-tickets",
            "https://seatgeek.com/calvin-harris-tickets/las-vegas-nevada-omnia-2026-12-05-10-pm/concert/1",
            "https://seatgeek.com/parking-calvin-harris-tickets/chicago-illinois-parking-2026-12-12-9-pm/parking/2",
            "https://seatgeek.com/calvin-harris-tickets/chicago-illinois-united-center-2026-12-12-9-pm/concert/3",
        ]
        #expect(PriceReader.showLink(in: links, for: calvin)?.absoluteString.hasSuffix("/concert/3") == true)
    }

    @Test func findsNothingWhenTheShowIsNotListed() {
        #expect(PriceReader.showLink(in: ["https://seatgeek.com/calvin-harris-tickets", "mailto:help@seatgeek.com"], for: calvin) == nil)
    }
}

/// Matt: show when a price from another site was last checked, since it doesn't update itself.
struct PriceAgeTests {
    private let now = ISO8601DateFormatter().date(from: "2026-12-02T15:00:00Z")!

    private func priced(checkedMinutesAgo minutes: Double) -> Concert {
        makeConcert(id: "a").applyingCheckedPrice(
            CheckedPrice(amount: 24, site: "SeatGeek", checkedOn: now.addingTimeInterval(-minutes * 60))
        )
    }

    /// Matt asked for minutes and hours, not just days.
    @Test func saysHowLongAgoAPriceWasCheckedDownToTheMinute() {
        #expect(priced(checkedMinutesAgo: 0.5).priceAge(now: now) == "just now")
        #expect(priced(checkedMinutesAgo: 5).priceAge(now: now) == "5m ago")
        #expect(priced(checkedMinutesAgo: 3 * 60 + 10).priceAge(now: now) == "3h ago")
        #expect(priced(checkedMinutesAgo: 2 * 24 * 60).priceAge(now: now) == "2d ago")
        #expect(priced(checkedMinutesAgo: 21 * 24 * 60).priceAge(now: now) == "3w ago")
    }

    @Test func ticketmasterPricesHaveNoAge() {
        let live = makeConcert(id: "b", price: PriceRange(min: 50, max: 90, currencyCode: "USD"))
        #expect(live.priceAge(now: now) == nil)
    }
}

/// Matt: a few days after checking an Interested show's price, remind them to check again,
/// and tapping the reminder goes straight to checking it.
struct PriceCheckReminderTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = ISO8601DateFormatter().date(from: "2026-12-02T15:00:00Z")!

    private func show(_ id: String, on date: String = "2026-12-20", status: ShowStatus = .interested) -> SavedShow {
        SavedShow(concert: makeConcert(id: id, performers: [id], date: date), status: status, reason: nil)
    }

    private func checked(daysAgo days: Int) -> CheckedPrice {
        CheckedPrice(amount: 47, site: "SeatGeek", checkedOn: calendar.date(byAdding: .day, value: -days, to: now)!)
    }

    @Test func remindsThreeDaysAfterTheLastCheckAt10AM() throws {
        let checkedOn = checked(daysAgo: 1).checkedOn
        let date = try #require(PriceCheckSchedule.reminderDate(lastChecked: checkedOn, for: show("Rhye").concert, now: now, calendar: calendar))
        let due = calendar.date(byAdding: .day, value: 3, to: checkedOn)!
        #expect(calendar.isDate(date, inSameDayAs: due))
        #expect(calendar.component(.hour, from: date) == 10)
    }

    @Test func anOverdueCheckRemindsAtTheNext10AMNotRightAway() throws {
        let date = try #require(PriceCheckSchedule.reminderDate(lastChecked: checked(daysAgo: 10).checkedOn, for: show("Rhye").concert, now: now, calendar: calendar))
        #expect(date > now)
        #expect(calendar.component(.hour, from: date) == 10)
    }

    @Test func noReminderOnceTheShowIsHereOrIfNeverChecked() {
        #expect(PriceCheckSchedule.reminderDate(lastChecked: checked(daysAgo: 1).checkedOn, for: show("Soon", on: "2026-12-03").concert, now: now, calendar: calendar) == nil)
        #expect(PriceCheckSchedule.reminderDate(lastChecked: nil, for: show("Rhye").concert, now: now, calendar: calendar) == nil)
    }

    @Test func onlyInterestedShowsWithACheckedPriceGetOne() async {
        let center = FakeNotificationCenter()
        let reminders = ShowReminders(center: center)
        await reminders.sync(
            with: [show("Rhye"), show("NoPrice"), show("Going", status: .going)],
            prices: ["Rhye": checked(daysAgo: 1), "Going": checked(daysAgo: 1)],
            now: now
        )
        let priceChecks = center.scheduled.keys.filter(PriceCheckSchedule.isReminderIdentifier)
        #expect(priceChecks == [PriceCheckSchedule.identifier(for: "Rhye")])
        let request = center.scheduled[PriceCheckSchedule.identifier(for: "Rhye")]
        #expect(request?.content.userInfo[PriceCheckSchedule.concertIDKey] as? String == "Rhye")
        #expect(request?.content.title == "Check prices: Rhye")
    }
}

/// Found by the second break-it run: one word of the headliner anywhere in the address
/// was enough to call a page this show.
struct PageMatchingTests {
    private func show(_ performers: [String], on date: String = "2026-12-12") -> Concert {
        Concert(
            id: "x", name: performers[0], performerNames: performers, genreIDs: [], localDate: date, localTime: nil,
            venueName: nil, cityName: nil, priceRange: nil, genre: nil, imageURL: nil, ticketURL: nil, isCancelled: false
        )
    }

    private func page(_ address: String, _ concert: Concert) -> PriceReader.Page {
        PriceReader.page(URL(string: address), for: concert)
    }

    @Test func aCityOrVenueInTheAddressIsNotTheArtist() {
        let chicagoTheBand = show(["Chicago"])
        #expect(page("https://seatgeek.com/drake-tickets/chicago-illinois-united-center-2026-12-12-8-pm/concert/1", chicagoTheBand) == .otherShow)
        #expect(page("https://seatgeek.com/chicago-tickets/rosemont-illinois-allstate-arena-2026-12-12-8-pm/concert/2", chicagoTheBand) == .thisShow)
        let rufus = show(["Rüfüs Du Sol"])
        #expect(page("https://seatgeek.com/bears-tickets/chicago-illinois-soldier-field-2026-12-12-7-pm/concert/3", rufus) == .otherShow)
        #expect(page("https://seatgeek.com/rufus-du-sol-tickets/chicago-illinois-soldier-field-2026-12-12-7-pm/concert/4", rufus) == .thisShow)
    }

    @Test func everyTellingWordOfTheNameMustBeThere() {
        let twoDoor = show(["Two Door Cinema Club"])
        #expect(page("https://www.stubhub.com/house-club-night-chicago-tickets-12-12-2026/event/5/", twoDoor) == .otherShow)
        #expect(page("https://www.stubhub.com/two-door-cinema-club-chicago-tickets-12-12-2026/event/6/", twoDoor) == .thisShow)
        // A whole word, not part of one: "art" isn't found in "party".
        #expect(page("https://seatgeek.com/party-tickets/chicago-illinois-x-2026-12-12-8-pm/concert/7", show(["Art Show"])) == .otherShow)
    }

    @Test func anotherOfTheShowsNamesCanMatch() {
        let jingleBall = show(["103.5 Kiss FM's Jingle Ball", "iHeartRadio Jingle Ball"], on: "2026-12-07")
        #expect(page("https://seatgeek.com/iheartradio-jingle-ball-tickets/rosemont-illinois-allstate-arena-2026-12-07-7-pm/concert/8", jingleBall) == .thisShow)
    }
}

/// Matt saw the concert page keep its old "Checked on…" date after checking a price from it.
struct LivePriceOnConcertPageTests {
    @Test func aReCheckReplacesTheSavedPriceTheShowWasOpenedWith() {
        let old = CheckedPrice(amount: 47, site: "SeatGeek", checkedOn: Date(timeIntervalSince1970: 1_000))
        let new = CheckedPrice(amount: 47, site: "SeatGeek", checkedOn: Date(timeIntervalSince1970: 9_000))
        let opened = makeConcert(id: "r").applyingCheckedPrice(old)
        #expect(opened.updatingCheckedPrice(new).priceCheckedOn == new.checkedOn)
    }

    @Test func aShowWithoutASavedPriceStillTakesOnlyACheaperOne() {
        let ticketmaster = makeConcert(id: "t", price: PriceRange(min: 50, max: 90, currencyCode: "USD"))
        let higher = CheckedPrice(amount: 80, site: "SeatGeek", checkedOn: .now)
        #expect(ticketmaster.updatingCheckedPrice(higher).priceSource == nil)
        #expect(ticketmaster.updatingCheckedPrice(CheckedPrice(amount: 30, site: "SeatGeek", checkedOn: .now)).priceRange?.min == 30)
    }
}

/// Found by the second break-it run.
struct SecondBreakItFixesTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = ISO8601DateFormatter().date(from: "2026-12-02T15:00:00Z")!

    @Test func aShowCheckedOnThisSiteLeavesCheckAllPrices() throws {
        let defaults = try #require(UserDefaults(suiteName: "SecondBreakItFixes.checks"))
        defaults.removePersistentDomain(forName: "SecondBreakItFixes.checks")
        let store = CheckedPricesStore(defaults: defaults)
        store.save(CheckedPrice(amount: 47, site: "SeatGeek", checkedOn: now), forConcertID: "rhye")
        #expect(!store.wasCheckedSinceItsPrice(concertID: "rhye", on: .stubHub))
        store.recordCheck(concertID: "rhye", on: .stubHub, at: now.addingTimeInterval(60))
        #expect(CheckedPricesStore(defaults: defaults).wasCheckedSinceItsPrice(concertID: "rhye", on: .stubHub))
        // A newer price found elsewhere makes it worth checking again.
        store.save(CheckedPrice(amount: 40, site: "SeatGeek", checkedOn: now.addingTimeInterval(120)), forConcertID: "rhye")
        #expect(!store.wasCheckedSinceItsPrice(concertID: "rhye", on: .stubHub))
    }

    @Test func theReminderSaysHowManyDaysItReallyHasBeen() {
        let concert = makeConcert(id: "t", performers: ["Tyla"])
        let price = CheckedPrice(amount: 81, site: "SeatGeek", checkedOn: calendar.date(byAdding: .day, value: -10, to: now)!)
        let message = PriceCheckSchedule.message(for: concert, price: price, remindingAt: now, calendar: calendar)
        #expect(message.body == "Last checked 10 days ago on SeatGeek (from $81). Tap to check again.")
    }
}
