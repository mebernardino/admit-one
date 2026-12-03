import Foundation

/// Remembers which Ticketmaster artist matches each Spotify artist, so the
/// slow one-per-artist lookups only happen the first time.
struct AttractionCache {
    private struct Entry: Codable {
        /// nil means Ticketmaster has no matching artist.
        let match: TicketmasterArtist?
        let checkedAt: Date
    }

    /// Versioned so entries saved before genres were stored get looked up again.
    private static let storageKey = "attractionCache.v2"
    /// Artists without a match are rechecked weekly in case they get added.
    private static let missExpiry: TimeInterval = 7 * 24 * 60 * 60

    let defaults: UserDefaults

    /// Returns nil if the artist hasn't been looked up recently.
    func lookup(spotifyArtistID: String, now: Date = .now) -> TicketmasterArtist?? {
        guard let entry = entries()[spotifyArtistID] else { return nil }
        if entry.match == nil && now.timeIntervalSince(entry.checkedAt) > Self.missExpiry { return nil }
        return .some(entry.match)
    }

    func store(_ match: TicketmasterArtist?, forSpotifyArtistID spotifyArtistID: String, now: Date = .now) {
        var updated = entries()
        updated[spotifyArtistID] = Entry(match: match, checkedAt: now)
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private func entries() -> [String: Entry] {
        defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }
}

/// Saves the user's library listening counts for a day, since reading every
/// liked song and playlist takes many requests.
struct LibraryProfileCache {
    private struct Snapshot: Codable {
        let profile: ListeningProfile
        let fetchedAt: Date
    }

    /// Versioned so profiles counted under older rules get re-read.
    private static let storageKey = "libraryProfile.v7"
    private static let maxAge: TimeInterval = 24 * 60 * 60

    let defaults: UserDefaults

    func profile(now: Date = .now) -> ListeningProfile? {
        guard let data = defaults.data(forKey: Self.storageKey),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              now.timeIntervalSince(snapshot.fetchedAt) < Self.maxAge
        else { return nil }
        return snapshot.profile
    }

    func store(_ profile: ListeningProfile, now: Date = .now) {
        if let data = try? JSONEncoder().encode(Snapshot(profile: profile, fetchedAt: now)) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

/// Nearby shows by other artists in a genre the user listens to.
struct GenreRecommendation: Identifiable, Equatable {
    let genre: MusicGenre
    let groups: [ConcertGroup]

    var id: String { genre.id }
}

struct ConcertResults: Equatable {
    /// Shows by artists the user listens to, grouped by artist, best match first.
    let recommended: [ConcertGroup]
    /// Shows by artists the user used to play a lot but hasn't lately.
    let revisit: [ConcertGroup]
    let genreSections: [GenreRecommendation]
    /// What the user listens to, for marking liked songs in setlists.
    var profile: ListeningProfile = [:]

    var isEmpty: Bool { recommended.isEmpty && revisit.isEmpty && genreSections.isEmpty }
}

/// Finds concerts for the user: downloads every music event in their area, then
/// ranks the ones by artists they listen to and groups the rest by favorite genre.
struct ConcertFinder {
    /// Ticketmaster only returns the first 1,000 results of any one search.
    static let maxResultsPerSearch = 1000
    /// Favorite artists' shows are shown this far ahead, even past the user's end date.
    static let favoritesLookAheadMonths = 12
    /// Artists per favorites search, to keep the URL a reasonable length.
    static let artistsPerSearch = 25
    static let recommendedGenreCount = 3
    static let artistsPerGenre = 10
    /// Ticketmaster requests in flight at once. The API's pacer still starts them at
    /// most 5 a second; this just lets one slow response not hold up the rest.
    static let ticketmasterRequestsAtOnce = 5

    let spotify: SpotifyAPI
    let ticketmaster: TicketmasterAPI
    var attractionCache = AttractionCache(defaults: .standard)
    var libraryCache = LibraryProfileCache(defaults: .standard)

    /// Spotify and Ticketmaster are read at the same time: the nearby search doesn't
    /// depend on what the user listens to, so it starts right away.
    func findConcerts(
        preferences: SearchPreferences,
        onProgress: @escaping (LoadingStage) -> Void
    ) async throws -> ConcertResults {
        onProgress(.readingArtists)
        let dateRange = preferences.effectiveDateRange()
        let area = TicketmasterAPI.areaQuery(for: preferences)
        async let nearbySearch = Self.allEvents(
            from: dateRange.start, to: dateRange.end,
            fetchPage: ticketmaster.eventPageFetcher(area: area, attractionIDs: nil)
        )

        let (profile, topArtists) = try await listening(onProgress: onProgress)
        let favoriteMatches = try await ticketmasterMatches(for: topArtists, onProgress: onProgress)
        let favoriteGenres = Self.favoriteGenres(of: favoriteMatches, count: Self.recommendedGenreCount)

        // Big tours go on sale far ahead, so look further out for favorite artists only.
        let lookAheadEnd = Calendar.current.date(byAdding: .month, value: Self.favoritesLookAheadMonths, to: dateRange.start)!
        let favoriteIDs = lookAheadEnd > dateRange.end ? favoriteMatches.map(\.attractionID) : []
        let batches = stride(from: 0, to: favoriteIDs.count, by: Self.artistsPerSearch).map {
            Array(favoriteIDs[$0..<min($0 + Self.artistsPerSearch, favoriteIDs.count)])
        }
        async let aheadSearch = events(byArtistBatches: batches, area: area, from: dateRange.end, to: lookAheadEnd)

        onProgress(.findingConcerts(area: preferences.areaSummary))
        var nearbyConcerts = try await nearbySearch
        if !batches.isEmpty { onProgress(.lookingAhead) }
        nearbyConcerts += try await aheadSearch

        // Shows without a Ticketmaster price are kept for now: a price the user saved from
        // another site can fill one in. The list hides any still unpriced if the user
        // turned off unlisted prices (see `ConcertResults.applyingCheckedPrices`).
        var keepingUnpriced = preferences
        keepingUnpriced.includeUnlistedPrices = true
        var results = Self.organize(
            ConcertFilter.apply(nearbyConcerts, preferences: keepingUnpriced),
            profile: profile,
            favoriteGenres: favoriteGenres
        )
        results.profile = profile
        return results
    }

    /// Every show in the area and dates by the artists in each batch, all batches at once.
    private func events(byArtistBatches batches: [[String]], area: [URLQueryItem], from start: Date, to end: Date) async throws -> [Concert] {
        let ticketmaster = ticketmaster
        let concertsByBatch = try await concurrentMap(batches, maxAtOnce: batches.count) { batch in
            try await Self.allEvents(from: start, to: end, fetchPage: ticketmaster.eventPageFetcher(area: area, attractionIDs: batch))
        }
        return concertsByBatch.flatMap { $0 }
    }

    /// What the user listens to, and their top artists most played first. Every part
    /// is read at the same time; the library only when its daily copy is out of date.
    private func listening(onProgress: (LoadingStage) -> Void) async throws -> (ListeningProfile, [Artist]) {
        async let topArtistsRequest = spotify.topArtistsByTimeRange()
        async let recentRequest = spotify.recentListening()
        var profile: ListeningProfile
        if let cached = libraryCache.profile() {
            profile = cached
        } else {
            onProgress(.readingLibrary)
            profile = try await spotify.libraryProfile()
            libraryCache.store(profile)
        }
        // Top songs and recent plays change daily, so they're read fresh rather than cached.
        for recent in try await recentRequest.values {
            profile.update(recent.displayName) {
                $0.topTrackCounts = recent.topTrackCounts
                $0.recentPlays = recent.recentPlays
            }
        }
        let topArtistsByRange = try await topArtistsRequest
        for (range, artists) in topArtistsByRange {
            for (index, artist) in artists.enumerated() {
                profile.update(artist.name) { $0.topRanks[range] = index + 1 }
            }
        }
        let topArtists = SpotifyAPI.mergedWithoutDuplicates(
            [.lastSixMonths, .lastMonth, .allTime].map { topArtistsByRange[$0] ?? [] }
        )
        return (profile, topArtists)
    }

    /// Looks up the user's top artists on Ticketmaster, mainly to learn their genres.
    /// Artists not looked up recently are looked up together, in the artists' order.
    private func ticketmasterMatches(for artists: [Artist], onProgress: @escaping (LoadingStage) -> Void) async throws -> [TicketmasterArtist] {
        let uncached = artists.filter { attractionCache.lookup(spotifyArtistID: $0.id) == nil }
        if !uncached.isEmpty {
            let progress = LookupProgress()
            onProgress(.learningGenres(done: 0, total: uncached.count))
            let ticketmaster = ticketmaster
            let found = try await concurrentMap(uncached, maxAtOnce: Self.ticketmasterRequestsAtOnce) { artist in
                let match = try await ticketmaster.artist(named: artist.name)
                progress.done += 1
                onProgress(.learningGenres(done: progress.done, total: uncached.count))
                return match
            }
            for (artist, match) in zip(uncached, found) {
                attractionCache.store(match, forSpotifyArtistID: artist.id)
            }
        }
        return artists.compactMap { attractionCache.lookup(spotifyArtistID: $0.id) ?? nil }
    }

    /// How many artist lookups have finished, for the loading message.
    private final class LookupProgress {
        var done = 0
    }

    /// Fetches every event in a date range. A range with more events than Ticketmaster
    /// will return is split in half until each part fits; the halves, and the pages
    /// after the first, are fetched at the same time.
    static func allEvents(
        from start: Date,
        to end: Date,
        fetchPage: @escaping @MainActor (_ start: Date, _ end: Date, _ page: Int) async throws -> EventPage
    ) async throws -> [Concert] {
        let firstPage = try await fetchPage(start, end, 0)
        let isSplittable = end.timeIntervalSince(start) > 24 * 60 * 60
        if firstPage.totalMatching > maxResultsPerSearch && isSplittable {
            let middle = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
            async let firstHalf = allEvents(from: start, to: middle, fetchPage: fetchPage)
            async let secondHalf = allEvents(from: middle, to: end, fetchPage: fetchPage)
            return try await firstHalf + secondHalf
        }

        let reachable = min(firstPage.totalMatching, maxResultsPerSearch)
        let pageCount = (reachable + TicketmasterAPI.pageSize - 1) / TicketmasterAPI.pageSize
        let laterPages = try await concurrentMap(Array(stride(from: 1, to: pageCount, by: 1)), maxAtOnce: ticketmasterRequestsAtOnce) { page in
            try await fetchPage(start, end, page).concerts
        }
        return firstPage.concerts + laterPages.flatMap { $0 }
    }

    /// Ranks shows by artists the user listens to, best match first (ties go to
    /// the sooner show), grouped by artist; artists they've drifted away from go
    /// in their own section. Remaining shows fill the favorite-genre sections,
    /// up to `artistsPerGenre` artists each.
    static func organize(
        _ concerts: [Concert],
        profile: ListeningProfile,
        favoriteGenres: [MusicGenre],
        now: Date = .now
    ) -> ConcertResults {
        var recommended: [RecommendedConcert] = []
        var genreShows: [MusicGenre: [Concert]] = [:]

        for concert in concerts {
            if let recommendation = ListeningScore.recommendation(for: concert, profile: profile, now: now) {
                recommended.append(recommendation)
            } else if let genre = favoriteGenres.first(where: { concert.genreIDs.contains($0.id) }) {
                genreShows[genre, default: []].append(concert)
            }
        }

        func groupedBestFirst(_ recommendations: [RecommendedConcert]) -> [ConcertGroup] {
            let bestFirst = recommendations.sorted {
                $0.score != $1.score ? $0.score > $1.score : $0.concert.sortKey < $1.concert.sortKey
            }
            return ConcertGroup.grouping(
                bestFirst.map(\.concert),
                reasons: Dictionary(uniqueKeysWithValues: bestFirst.map { ($0.id, $0.reason) })
            )
        }

        return ConcertResults(
            recommended: groupedBestFirst(recommended.filter { !$0.isRevisit }),
            revisit: groupedBestFirst(recommended.filter(\.isRevisit)),
            genreSections: favoriteGenres.compactMap { genre in
                genreShows[genre].map {
                    GenreRecommendation(genre: genre, groups: Array(ConcertGroup.grouping($0).prefix(artistsPerGenre)))
                }
            }
        )
    }

    /// The genres shared by the most of the user's artists. Ties go to the genre
    /// of the more-listened artist, since artists arrive most-listened first.
    static func favoriteGenres(of artists: [TicketmasterArtist], count: Int) -> [MusicGenre] {
        var tally: [MusicGenre: (artists: Int, firstSeen: Int)] = [:]
        for (index, genre) in artists.compactMap(\.genre).enumerated() {
            tally[genre, default: (0, index)].artists += 1
        }
        return tally
            .sorted { ($0.value.artists, -$0.value.firstSeen) > ($1.value.artists, -$1.value.firstSeen) }
            .prefix(count)
            .map(\.key)
    }
}
