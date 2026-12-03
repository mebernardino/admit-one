import Foundation

enum TicketmasterConfig {
    /// Read from Info.plist, which gets it from Config/Secrets.xcconfig at build time.
    static var apiKey: String? {
        guard let apiKey = Bundle.main.object(forInfoDictionaryKey: "TicketmasterAPIKey") as? String,
              !apiKey.isEmpty
        else { return nil }
        return apiKey
    }
}

enum TicketmasterError: LocalizedError, Equatable {
    case missingAPIKey
    case invalidAPIKey
    case rateLimited
    case requestFailed(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "The Ticketmaster API key is missing. Add TICKETMASTER_API_KEY to Config/Secrets.xcconfig."
        case .invalidAPIKey:
            "Ticketmaster didn't accept the API key. Check TICKETMASTER_API_KEY in Config/Secrets.xcconfig."
        case .rateLimited:
            "Ticketmaster is getting too many requests right now. Wait a minute and try again."
        case .requestFailed(let statusCode):
            "Ticketmaster returned an error (code \(statusCode)). Check your connection and try again."
        }
    }
}

/// A music genre as Ticketmaster labels it, used for recommendations.
struct MusicGenre: Codable, Hashable {
    let id: String
    let name: String
}

/// A Spotify artist's match on Ticketmaster.
struct TicketmasterArtist: Codable, Equatable {
    let attractionID: String
    let genre: MusicGenre?
}

/// Compares artist names the way people read them: ignoring case, accents, and stray spaces.
enum ArtistName {
    static func normalized(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }
}

/// One page of an event search, plus how many events match in total.
struct EventPage {
    let concerts: [Concert]
    let totalMatching: Int
}

/// Searches the Ticketmaster Discovery API for artists ("attractions") and events.
struct TicketmasterAPI {
    private static let baseURL = URL(string: "https://app.ticketmaster.com/discovery/v2")!
    static let pageSize = 200
    /// Ticketmaster allows 5 requests per second; stay safely under it. Shared by every
    /// copy, so requests made at the same time still take turns.
    /// Requests can arrive bunched together after leaving evenly, so this leaves some room.
    private static let pacer = RequestPacer(interval: .milliseconds(250))

    let apiKey: String
    var urlSession: URLSession = .shared

    /// Finds the Ticketmaster attraction whose name matches a Spotify artist exactly,
    /// so a search for "Muse" doesn't pick up "Muse Tribute Band".
    func artist(named artistName: String) async throws -> TicketmasterArtist? {
        let response: AttractionSearchResponse = try await get("attractions.json", query: [
            URLQueryItem(name: "keyword", value: artistName),
            URLQueryItem(name: "classificationName", value: "music"),
            URLQueryItem(name: "size", value: "10"),
        ])
        return Self.bestMatch(for: artistName, in: response.embedded?.attractions ?? [])
    }

    /// The search filters for where the user wants shows.
    static func areaQuery(for preferences: SearchPreferences) -> [URLQueryItem] {
        switch preferences.searchArea {
        case .nearPlace:
            guard let place = preferences.place else { return [] }
            return [
                URLQueryItem(name: "geoPoint", value: Geohash.encode(latitude: place.latitude, longitude: place.longitude)),
                URLQueryItem(name: "radius", value: String(preferences.radiusMiles)),
                URLQueryItem(name: "unit", value: "miles"),
            ]
        case .region:
            let states = preferences.searchesByState && !preferences.stateCodes.isEmpty
                ? [URLQueryItem(name: "stateCode", value: preferences.stateCodes.joined(separator: ","))]
                : []
            return states + [URLQueryItem(name: "countryCode", value: preferences.countryCode)]
        }
    }

    /// One page of music events in an area (see `areaQuery`) and dates: every
    /// one, or only those by the given Ticketmaster artists.
    func musicEvents(
        area: [URLQueryItem],
        from start: Date,
        to end: Date,
        attractionIDs: [String]? = nil,
        page: Int
    ) async throws -> EventPage {
        let dateFormatter = ISO8601DateFormatter()
        let artistFilter = attractionIDs.map { [URLQueryItem(name: "attractionId", value: $0.joined(separator: ","))] } ?? []
        let response: EventSearchResponse = try await get("events.json", query: artistFilter + area + [
            URLQueryItem(name: "segmentName", value: "Music"),
            URLQueryItem(name: "startDateTime", value: dateFormatter.string(from: start)),
            URLQueryItem(name: "endDateTime", value: dateFormatter.string(from: end)),
            URLQueryItem(name: "sort", value: "date,asc"),
            URLQueryItem(name: "size", value: String(Self.pageSize)),
            URLQueryItem(name: "page", value: String(page)),
        ])
        return EventPage(
            concerts: (response.embedded?.events ?? []).compactMap(Concert.init(ticketmasterEvent:)),
            totalMatching: response.page?.totalElements ?? 0
        )
    }

    /// Fetches one page of `musicEvents` for a date range, for `ConcertFinder.allEvents`.
    nonisolated func eventPageFetcher(area: [URLQueryItem], attractionIDs: [String]?) -> @MainActor @Sendable (Date, Date, Int) async throws -> EventPage {
        { start, end, page in
            try await musicEvents(area: area, from: start, to: end, attractionIDs: attractionIDs, page: page)
        }
    }

    static func bestMatch(for artistName: String, in attractions: [AttractionDTO]) -> TicketmasterArtist? {
        let target = ArtistName.normalized(artistName)
        guard let attraction = attractions.first(where: { ArtistName.normalized($0.name) == target }) else { return nil }
        return TicketmasterArtist(attractionID: attraction.id, genre: attraction.classifications?.first?.mostSpecificGenre)
    }

    private func get<Response: Decodable>(_ path: String, query: [URLQueryItem], retriesLeft: Int = 2) async throws -> Response {
        var components = URLComponents(url: Self.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query + [URLQueryItem(name: "apikey", value: apiKey)]

        try await Self.pacer.waitForTurn()
        let (data, response) = try await urlSession.data(from: components.url!)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200:
            do {
                return try JSONDecoder().decode(Response.self, from: data)
            } catch let error as DecodingError {
                throw UnexpectedResponseError(service: "Ticketmaster", request: path, decodingError: error)
            }
        case 401:
            throw TicketmasterError.invalidAPIKey
        case 429 where retriesLeft > 0:
            // Over the per-second limit: the next second has room, so wait and try again.
            try await Task.sleep(for: .seconds(1))
            return try await get(path, query: query, retriesLeft: retriesLeft - 1)
        case 429:
            throw TicketmasterError.rateLimited
        case let statusCode:
            throw TicketmasterError.requestFailed(statusCode: statusCode)
        }
    }
}

// MARK: - Ticketmaster JSON

struct NamedDTO: Decodable {
    let id: String?
    let name: String?

    init(id: String? = nil, name: String?) {
        self.id = id
        self.name = name
    }
}

struct ClassificationDTO: Decodable {
    let genre: NamedDTO?
    let subGenre: NamedDTO?

    init(genre: NamedDTO?, subGenre: NamedDTO? = nil) {
        self.genre = genre
        self.subGenre = subGenre
    }

    /// The sub-genre ("Alternative Rock") when there is a real one, else the genre ("Rock").
    var mostSpecificGenre: MusicGenre? {
        for candidate in [subGenre, genre] {
            if let id = candidate?.id, let name = candidate?.name, !Self.placeholderNames.contains(name) {
                return MusicGenre(id: id, name: name)
            }
        }
        return nil
    }

    private static let placeholderNames: Set = ["Undefined", "Other"]
}

struct AttractionDTO: Decodable {
    let id: String
    let name: String
    let classifications: [ClassificationDTO]?

    init(id: String, name: String, classifications: [ClassificationDTO]? = nil) {
        self.id = id
        self.name = name
        self.classifications = classifications
    }
}

struct AttractionSearchResponse: Decodable {
    struct Embedded: Decodable {
        let attractions: [AttractionDTO]
    }

    let embedded: Embedded?

    enum CodingKeys: String, CodingKey {
        case embedded = "_embedded"
    }
}

struct EventDTO: Decodable {
    struct Dates: Decodable {
        struct Start: Decodable {
            let localDate: String?
            let localTime: String?
        }

        struct Status: Decodable {
            let code: String?
        }

        let start: Start?
        let status: Status?
    }

    struct Image: Decodable {
        let url: URL
        let width: Int?
    }

    struct Price: Decodable {
        let currency: String?
        let min: Double?
        let max: Double?
    }

    struct Venue: Decodable {
        struct State: Decodable {
            let stateCode: String?
        }

        struct Address: Decodable {
            let line1: String?
        }

        struct Location: Decodable {
            let latitude: String?
            let longitude: String?
        }

        let name: String?
        let city: NamedDTO?
        let state: State?
        let address: Address?
        let postalCode: String?
        let location: Location?
        let parkingDetail: String?
    }

    struct Attraction: Decodable {
        /// Ticketmaster occasionally lists a performer without a name.
        let name: String?
    }

    struct Embedded: Decodable {
        let venues: [Venue]?
        let attractions: [Attraction]?
    }

    let id: String
    let name: String
    let url: URL?
    let images: [Image]?
    let dates: Dates?
    let priceRanges: [Price]?
    let classifications: [ClassificationDTO]?
    let seatmap: Seatmap?
    let embedded: Embedded?

    struct Seatmap: Decodable {
        let staticUrl: URL?
    }

    enum CodingKeys: String, CodingKey {
        case id, name, url, images, dates, priceRanges, classifications, seatmap
        case embedded = "_embedded"
    }
}

struct EventSearchResponse: Decodable {
    struct Embedded: Decodable {
        let events: [EventDTO]
    }

    struct Page: Decodable {
        let totalElements: Int?
    }

    let embedded: Embedded?
    let page: Page?

    enum CodingKeys: String, CodingKey {
        case embedded = "_embedded"
        case page
    }
}

extension Concert {
    init?(ticketmasterEvent event: EventDTO) {
        guard let localDate = event.dates?.start?.localDate else { return nil }
        let venue = event.embedded?.venues?.first

        let prices = (event.priceRanges ?? []).filter { $0.min != nil }
        let priceRange = prices.isEmpty ? nil : PriceRange(
            min: prices.compactMap(\.min).min()!,
            max: prices.compactMap { $0.max ?? $0.min }.max()!,
            currencyCode: prices.first?.currency ?? "USD"
        )

        let images = event.images ?? []
        let classification = event.classifications?.first
        let cityName = [venue?.city?.name, venue?.state?.stateCode].compactMap { $0 }.joined(separator: ", ")

        self.init(
            id: event.id,
            name: event.name.repairingMisreadUTF8,
            performerNames: event.embedded?.attractions?.compactMap { $0.name?.repairingMisreadUTF8 } ?? [],
            genreIDs: [classification?.genre?.id, classification?.subGenre?.id].compactMap { $0 },
            localDate: localDate,
            localTime: event.dates?.start?.localTime,
            venueName: venue?.name?.repairingMisreadUTF8,
            cityName: cityName.isEmpty ? nil : cityName,
            priceRange: priceRange,
            // Ticketmaster labels unknown genres "Undefined".
            genre: classification?.genre?.name.flatMap { $0 == "Undefined" ? nil : $0 },
            // Images aren't in size order; take the smallest that still looks sharp as a thumbnail.
            imageURL: (images.filter { ($0.width ?? 0) >= 200 }.min { ($0.width ?? 0) < ($1.width ?? 0) } ?? images.first)?.url,
            ticketURL: event.url,
            isCancelled: event.dates?.status?.code == "cancelled"
        )
        venueAddress = Self.address(of: venue)
        venueLatitude = venue?.location?.latitude.flatMap(Double.init)
        venueLongitude = venue?.location?.longitude.flatMap(Double.init)
        parkingInfo = venue?.parkingDetail?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        seatMapURL = event.seatmap?.staticUrl
    }

    /// "1901 W Madison, Chicago, IL 60612", leaving out whatever parts are missing.
    private static func address(of venue: EventDTO.Venue?) -> String? {
        guard let venue else { return nil }
        let cityLine = [venue.city?.name, [venue.state?.stateCode, venue.postalCode].compactMap { $0 }.joined(separator: " ").nilIfEmpty]
            .compactMap { $0 }.joined(separator: ", ")
        return [venue.address?.line1, cityLine.nilIfEmpty].compactMap { $0 }.joined(separator: ", ").nilIfEmpty
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }

    /// Fixes text whose UTF-8 bytes were read one byte per character somewhere upstream.
    /// Ticketmaster lists "Keenan Trevon’s Flowers" that way: the curly apostrophe's three
    /// bytes arrive as "â" and two invisible control characters, shown as "TREVONÂS".
    ///
    /// Only text with those invisible characters (U+0080 to U+009F), which never belong in
    /// a name, is touched, and only when its bytes really are UTF-8, so a name like
    /// "Beyoncé" is left alone.
    var repairingMisreadUTF8: String {
        guard unicodeScalars.contains(where: { (0x80...0x9F).contains($0.value) }),
              unicodeScalars.allSatisfy({ $0.value <= 0xFF }),
              let repaired = String(bytes: unicodeScalars.map { UInt8($0.value) }, encoding: .utf8)
        else { return self }
        return repaired
    }
}
