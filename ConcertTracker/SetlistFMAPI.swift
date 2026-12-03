import Foundation

enum SetlistFMConfig {
    /// Read from Info.plist, which gets it from Config/Secrets.xcconfig at build time.
    static var apiKey: String? {
        guard let apiKey = Bundle.main.object(forInfoDictionaryKey: "SetlistFMAPIKey") as? String,
              !apiKey.isEmpty
        else { return nil }
        return apiKey
    }
}

enum SetlistFMError: LocalizedError, Equatable {
    case missingAPIKey
    case keyNotAccepted
    case requestFailed(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "Setlists need a setlist.fm API key. Add SETLISTFM_API_KEY to Config/Secrets.xcconfig."
        case .keyNotAccepted:
            "setlist.fm didn't accept the API key. Check that it's approved on setlist.fm/settings/api."
        case .requestFailed(let statusCode):
            "setlist.fm returned an error (code \(statusCode)). Try again later."
        }
    }
}

/// Songs an artist played at one show.
struct Setlist: Equatable {
    let artistName: String
    /// When the show was.
    let date: Date?
    let venueName: String?
    let cityName: String?
    let tourName: String?
    let songs: [String]

    var placeText: String? {
        let parts = [venueName, cityName].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Compares song titles loosely, since Spotify and setlist.fm write them
/// differently ("Kyoto - Remastered" vs. "Kyoto", "Song (feat. X)" vs. "Song").
enum SongTitle {
    static func normalized(_ title: String) -> String {
        var cleaned = title
        if let dashRange = cleaned.range(of: " - ") { cleaned = String(cleaned[..<dashRange.lowerBound]) }
        if let parenRange = cleaned.range(of: " (") { cleaned = String(cleaned[..<parenRange.lowerBound]) }
        return cleaned
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespaces)
    }
}

/// Looks up artists' recent setlists on setlist.fm.
struct SetlistFMAPI {
    private static let searchURL = URL(string: "https://api.setlist.fm/rest/1.0/search/setlists")!

    let apiKey: String
    var urlSession: URLSession = .shared

    /// The artist's most recent show that has songs listed, or nil if there isn't one.
    func latestSetlist(forArtistNamed artistName: String) async throws -> Setlist? {
        var components = URLComponents(url: Self.searchURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "artistName", value: artistName), URLQueryItem(name: "p", value: "1")]
        var request = URLRequest(url: components.url!)
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await urlSession.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200:
            do {
                let page = try JSONDecoder().decode(SetlistSearchResponse.self, from: data)
                return Self.latest(from: page, forArtistNamed: artistName)
            } catch let error as DecodingError {
                throw UnexpectedResponseError(service: "setlist.fm", request: "search/setlists", decodingError: error)
            }
        case 404:
            // setlist.fm answers "not found" when an artist has no setlists.
            return nil
        case 401, 403:
            throw SetlistFMError.keyNotAccepted
        case let statusCode:
            throw SetlistFMError.requestFailed(statusCode: statusCode)
        }
    }

    /// Picks the newest setlist by exactly this artist (not a tribute band with a
    /// similar name) that actually lists songs; future shows have none yet.
    static func latest(from page: SetlistSearchResponse, forArtistNamed artistName: String) -> Setlist? {
        let target = ArtistName.normalized(artistName)
        let dateParser = DateFormatter()
        dateParser.locale = Locale(identifier: "en_US_POSIX")
        dateParser.timeZone = TimeZone(identifier: "UTC")
        dateParser.dateFormat = "dd-MM-yyyy"

        return (page.setlist ?? [])
            .filter { ArtistName.normalized($0.artist.name) == target }
            .compactMap { entry -> Setlist? in
                let songs = (entry.sets?.set ?? []).flatMap { $0.song ?? [] }
                    .filter { $0.tape != true }
                    .map(\.name)
                    .filter { !$0.isEmpty }
                guard !songs.isEmpty else { return nil }
                let city = entry.venue?.city
                return Setlist(
                    artistName: entry.artist.name,
                    date: entry.eventDate.flatMap { dateParser.date(from: $0) },
                    venueName: entry.venue?.name,
                    cityName: [city?.name, city?.stateCode ?? city?.country?.name].compactMap { $0 }.joined(separator: ", ").nilIfEmpty,
                    tourName: entry.tour?.name,
                    songs: songs
                )
            }
            .max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }
}

// MARK: - setlist.fm JSON

struct SetlistSearchResponse: Decodable {
    struct Entry: Decodable {
        struct Artist: Decodable {
            let name: String
        }

        struct Venue: Decodable {
            struct City: Decodable {
                struct Country: Decodable {
                    let name: String?
                }

                let name: String?
                let stateCode: String?
                let country: Country?
            }

            let name: String?
            let city: City?
        }

        struct Tour: Decodable {
            let name: String?
        }

        struct Sets: Decodable {
            struct SongSet: Decodable {
                struct Song: Decodable {
                    let name: String
                    /// Recorded intros/outros played over the speakers, not performed.
                    let tape: Bool?
                }

                let song: [Song]?
            }

            let set: [SongSet]?
        }

        let eventDate: String?
        let artist: Artist
        let venue: Venue?
        let tour: Tour?
        let sets: Sets?
    }

    let setlist: [Entry]?
}
