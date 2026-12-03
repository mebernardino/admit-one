import Foundation

nonisolated struct Artist: Identifiable, Equatable {
    let id: String
    let name: String
    let genres: [String]
    let imageURL: URL?
}

nonisolated extension Artist: Decodable {
    private nonisolated struct SpotifyImage: Decodable {
        let url: URL
        let width: Int?
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, genres, images
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        // Spotify has been removing artist fields from its API, so tolerate missing ones.
        genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
        let images = try container.decodeIfPresent([SpotifyImage].self, forKey: .images) ?? []
        // Images come largest first; pick the smallest one that still looks sharp in a list row.
        imageURL = (images.last { ($0.width ?? 0) >= 160 } ?? images.first)?.url
    }
}

nonisolated struct TopArtistsResponse: Decodable {
    let items: [Artist]
}

/// The JSON from GET /me/following, which pages with a cursor instead of an offset.
nonisolated struct FollowedArtistsResponse: Decodable {
    nonisolated struct Page: Decodable {
        nonisolated struct Cursors: Decodable {
            let after: String?
        }

        let items: [Artist]
        let cursors: Cursors?
    }

    let artists: Page
}

/// Just enough of a track to know who's on it.
nonisolated struct TrackArtistsDTO: Decodable {
    nonisolated struct ArtistName: Decodable {
        let name: String
    }

    let name: String?
    let artists: [ArtistName]?

    /// Spotify lists the main artist first. Only they get credit for a song, so a
    /// featured artist the user doesn't otherwise listen to isn't recommended.
    var mainArtistName: String? { artists?.first?.name }

    /// Everyone after the main artist. They're listed with the song but get no credit for it.
    var featuredArtistNames: [String] { (artists ?? []).dropFirst().map(\.name) }
}

/// A page of liked songs from GET /me/tracks.
nonisolated struct SavedTracksResponse: Decodable {
    nonisolated struct Item: Decodable {
        let addedAt: String?
        let track: TrackArtistsDTO?

        enum CodingKeys: String, CodingKey {
            case addedAt = "added_at"
            case track
        }
    }

    let items: [Item]
    let next: URL?
    /// How many liked songs there are in all, so the remaining pages can be read at once.
    let total: Int?
}

/// A page of the user's top songs from GET /me/top/tracks.
nonisolated struct TopTracksResponse: Decodable {
    let items: [TrackArtistsDTO]
}

/// The user's last plays from GET /me/player/recently-played.
nonisolated struct RecentlyPlayedResponse: Decodable {
    nonisolated struct Item: Decodable {
        let track: TrackArtistsDTO?
    }

    let items: [Item]
}

/// A page of saved albums from GET /me/albums.
nonisolated struct SavedAlbumsResponse: Decodable {
    nonisolated struct Item: Decodable {
        let album: TrackArtistsDTO?
    }

    let items: [Item]
    let next: URL?
    let total: Int?
}

nonisolated struct PlaylistsResponse: Decodable {
    nonisolated struct Playlist: Decodable {
        nonisolated struct Owner: Decodable {
            let id: String
        }

        let id: String
        let owner: Owner
        let collaborative: Bool?
    }

    let items: [Playlist]
    let next: URL?
}

/// A page of GET /playlists/{id}/items. Spotify renamed `track` to `item` in 2026,
/// so accept either.
nonisolated struct PlaylistItemsResponse: Decodable {
    nonisolated struct Entry: Decodable {
        let item: TrackArtistsDTO?
        let track: TrackArtistsDTO?

        var mainArtistName: String? { (item ?? track)?.mainArtistName }
    }

    let items: [Entry]
    let next: URL?
}

nonisolated struct CurrentUserResponse: Decodable {
    let id: String
}

/// Calls the Spotify Web API on behalf of the logged-in user.
struct SpotifyAPI {
    enum TimeRange: String, CaseIterable, Identifiable, Codable, CodingKeyRepresentable {
        case lastMonth = "short_term"
        case lastSixMonths = "medium_term"
        case allTime = "long_term"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .lastMonth: "Last Month"
            case .lastSixMonths: "6 Months"
            case .allTime: "All Time"
            }
        }
    }

    private static let baseURL = URL(string: "https://api.spotify.com/v1")!
    /// Limits that keep loading a big library to a reasonable number of requests.
    private static let maxFollowedPages = 4
    private static let maxLikedSongPages = 40       // 2,000 songs
    private static let maxPlaylists = 50
    private static let maxPagesPerPlaylist = 5      // 500 songs each
    private static let maxSavedAlbumPages = 10      // 500 albums

    let session: SpotifySession
    var urlSession: URLSession = .shared

    /// The user's most-played artists over the given period.
    func topArtists(limit: Int, timeRange: TimeRange = .lastSixMonths) async throws -> [Artist] {
        let response: TopArtistsResponse = try await get("me/top/artists", query: [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "time_range", value: timeRange.rawValue),
        ])
        return response.items
    }

    func followedArtists() async throws -> [Artist] {
        var artists: [Artist] = []
        var after: String?
        for _ in 0..<Self.maxFollowedPages {
            var query = [URLQueryItem(name: "type", value: "artist"), URLQueryItem(name: "limit", value: "50")]
            if let after { query.append(URLQueryItem(name: "after", value: after)) }
            let response: FollowedArtistsResponse = try await get("me/following", query: query)
            artists += response.artists.items
            guard let next = response.artists.cursors?.after else { break }
            after = next
        }
        return artists
    }

    /// The user's top 50 artists for each time range, most played first.
    func topArtistsByTimeRange() async throws -> [TimeRange: [Artist]] {
        let ranges = TimeRange.allCases
        let lists = try await concurrentMap(ranges, maxAtOnce: ranges.count) { timeRange in
            try await topArtists(limit: 50, timeRange: timeRange)
        }
        return Dictionary(uniqueKeysWithValues: zip(ranges, lists))
    }

    /// How many of each artist's songs are in the user's top 50 songs for each
    /// time range, and in their last 50 plays. Not cached: it changes daily.
    func recentListening() async throws -> ListeningProfile {
        let ranges = TimeRange.allCases
        async let recentRequest: RecentlyPlayedResponse = get("me/player/recently-played", query: [
            URLQueryItem(name: "limit", value: String(ListeningScore.recentPlaysWindow)),
        ])
        let topTrackPages = try await concurrentMap(ranges, maxAtOnce: ranges.count) { timeRange in
            try await get("me/top/tracks", query: [
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "time_range", value: timeRange.rawValue),
            ]) as TopTracksResponse
        }
        var profile = ListeningProfile()
        for (timeRange, page) in zip(ranges, topTrackPages) {
            for name in page.items.compactMap(\.mainArtistName) {
                profile.update(name) { $0.topTrackCounts[timeRange, default: 0] += 1 }
            }
        }
        for name in try await recentRequest.items.compactMap({ $0.track?.mainArtistName }) {
            profile.update(name) { $0.recentPlays += 1 }
        }
        return profile
    }

    /// How often each artist shows up in the user's library: follows, liked songs
    /// (and how recently they were liked), saved albums, and the playlists they
    /// made or collaborate on. Each part, and each page of it, is read at the same time.
    func libraryProfile(now: Date = .now) async throws -> ListeningProfile {
        async let followedRequest = followedArtists()
        async let likedSongPagesRequest: [SavedTracksResponse] = everyPage(of: "me/tracks", maxPages: Self.maxLikedSongPages) { $0.total }
        async let albumPagesRequest: [SavedAlbumsResponse] = everyPage(of: "me/albums", maxPages: Self.maxSavedAlbumPages) { $0.total }
        async let playlistArtistsRequest = playlistSongArtists()

        var profile = ListeningProfile()
        for artist in try await followedRequest {
            profile.update(artist.name) { $0.isFollowed = true }
        }
        // Newest liked first, so each artist's liked songs list in the order they were liked.
        let recentCutoff = Calendar.current.date(byAdding: .day, value: -ListeningScore.recentDays, to: now)!
        for item in try await likedSongPagesRequest.flatMap(\.items) {
            profile.addLikedSong(item, recentCutoff: recentCutoff)
        }
        for name in try await albumPagesRequest.flatMap(\.items).compactMap({ $0.album?.mainArtistName }) {
            profile.update(name) { $0.savedAlbums += 1 }
        }
        for name in try await playlistArtistsRequest {
            profile.update(name) { $0.playlistSongs += 1 }
        }
        return profile
    }

    /// Spotify requests in flight at once for one list. Enough to be quick, few enough
    /// that Spotify doesn't ask the app to slow down.
    private static let requestsAtOnce = 6
    private static let libraryPageSize = 50

    /// Every page of a list of the user's saved items, in order. The first page says how
    /// many items there are, so the rest are requested together by position.
    private func everyPage<Page: Decodable & Sendable>(
        of path: String,
        maxPages: Int,
        total: (Page) -> Int?
    ) async throws -> [Page] {
        let limit = URLQueryItem(name: "limit", value: String(Self.libraryPageSize))
        let firstPage: Page = try await get(path, query: [limit])
        let itemCount = min(total(firstPage) ?? 0, maxPages * Self.libraryPageSize)
        let offsets = Array(stride(from: Self.libraryPageSize, to: itemCount, by: Self.libraryPageSize))
        let laterPages = try await concurrentMap(offsets, maxAtOnce: Self.requestsAtOnce) { offset in
            try await get(path, query: [limit, URLQueryItem(name: "offset", value: String(offset))]) as Page
        }
        return [firstPage] + laterPages
    }

    /// The main artist of every song in the playlists the user made or collaborates on.
    private func playlistSongArtists() async throws -> [String] {
        async let userRequest: CurrentUserResponse = get("me", query: [])
        let playlistsPage: PlaylistsResponse = try await get("me/playlists", query: [URLQueryItem(name: "limit", value: "50")])
        let userID = try await userRequest.id
        // Development Mode apps can only read songs in playlists the user made or collaborates on.
        let readablePlaylists = Array(playlistsPage.items
            .filter { $0.owner.id == userID || $0.collaborative == true }
            .prefix(Self.maxPlaylists))
        let artistsByPlaylist = try await concurrentMap(readablePlaylists, maxAtOnce: Self.requestsAtOnce) { playlist in
            var artists: [String] = []
            var itemsURL: URL? = Self.url("playlists/\(playlist.id)/items", query: [URLQueryItem(name: "limit", value: "100")])
            for _ in 0..<Self.maxPagesPerPlaylist {
                guard let pageURL = itemsURL else { break }
                let page: PlaylistItemsResponse = try await get(pageURL)
                artists += page.items.compactMap(\.mainArtistName)
                itemsURL = page.next
            }
            return artists
        }
        return artistsByPlaylist.flatMap { $0 }
    }

    static func mergedWithoutDuplicates(_ lists: [[Artist]]) -> [Artist] {
        var seenIDs = Set<String>()
        return lists.joined().filter { seenIDs.insert($0.id).inserted }
    }

    private static func url(_ path: String, query: [URLQueryItem]) -> URL {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query
        return components.url!
    }

    private func get<Response: Decodable>(_ path: String, query: [URLQueryItem]) async throws -> Response {
        try await get(Self.url(path, query: query))
    }

    /// Spotify's "next page" links are full URLs, so requests take a URL.
    private func get<Response: Decodable>(_ url: URL, retriesLeft: Int = 2) async throws -> Response {
        guard url.host() == Self.baseURL.host() else { throw SpotifyError.requestFailed(statusCode: 0) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(try await session.validAccessToken())", forHTTPHeaderField: "Authorization")

        let (data, response) = try await urlSession.data(for: request)
        let httpResponse = response as? HTTPURLResponse
        switch httpResponse?.statusCode ?? 0 {
        case 429 where retriesLeft > 0:
            // Too many requests at once: wait as long as Spotify asks, then try again.
            let waitSeconds = httpResponse?.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? 1
            try await Task.sleep(for: .seconds(min(max(waitSeconds, 1), 10)))
            return try await get(url, retriesLeft: retriesLeft - 1)
        case 200:
            do {
                return try JSONDecoder().decode(Response.self, from: data)
            } catch let error as DecodingError {
                throw UnexpectedResponseError(service: "Spotify", request: url.path(), decodingError: error)
            }
        case 401:
            session.signOut()
            throw SpotifyError.sessionExpired
        case 403:
            // In Development Mode, Spotify rejects users who aren't on the app's allowlist.
            throw SpotifyError.notAllowlisted
        case let statusCode:
            throw SpotifyError.requestFailed(statusCode: statusCode)
        }
    }
}
