import Foundation

enum SpotifyConfig {
    static let callbackScheme = "concerttracker"
    static let redirectURI = "concerttracker://callback"
    /// Top artists and songs, followed artists, liked songs and albums, the user's own playlists, and recent plays.
    static let scopes = "user-top-read user-follow-read user-library-read playlist-read-private playlist-read-collaborative user-read-recently-played"

    /// Read from Info.plist, which gets it from Config/Secrets.xcconfig at build time.
    static var clientID: String? {
        guard let clientID = Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String,
              !clientID.isEmpty
        else { return nil }
        return clientID
    }
}

enum SpotifyError: LocalizedError, Equatable {
    case missingClientID
    case loginDenied
    case invalidCallback
    case notAllowlisted
    case sessionExpired
    case requestFailed(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            "The Spotify Client ID is missing. Copy Config/Secrets.example.xcconfig to Config/Secrets.xcconfig and add it."
        case .loginDenied:
            "Spotify login was declined. The app needs permission to see your top artists."
        case .invalidCallback:
            "Spotify sent back an unexpected response. Please try logging in again."
        case .notAllowlisted:
            "This Spotify account isn't on the app's user list yet. Ask the app's owner to add your Spotify email in the Spotify developer dashboard."
        case .sessionExpired:
            "Your Spotify login expired. Please log in again."
        case .requestFailed(let statusCode):
            "Spotify returned an error (code \(statusCode)). Check your connection and try again."
        }
    }
}

struct SpotifyTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    /// The permissions the user granted. nil for logins saved before this was tracked.
    var scope: String?

    /// True if the user granted every permission the app currently asks for.
    var hasAllRequiredScopes: Bool {
        let granted = Set((scope ?? "").split(separator: " "))
        return SpotifyConfig.scopes.split(separator: " ").allSatisfy(granted.contains)
    }

    /// Treat tokens as expired a minute early so a request never races the deadline.
    var isExpired: Bool { expiresAt.addingTimeInterval(-60) <= .now }
}

/// The JSON Spotify returns from its token endpoint.
struct SpotifyTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int
    let scope: String?
}

/// Builds the login URL and trades login codes and refresh tokens for access tokens.
struct SpotifyAuthService {
    private static let authorizeURL = URL(string: "https://accounts.spotify.com/authorize")!
    private static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!

    let clientID: String
    var urlSession: URLSession = .shared

    func authorizationURL(codeChallenge: String, state: String) -> URL {
        var components = URLComponents(url: Self.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: SpotifyConfig.redirectURI),
            URLQueryItem(name: "scope", value: SpotifyConfig.scopes),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url!
    }

    /// Pulls the login code out of the URL Spotify redirects back to.
    static func authorizationCode(from callbackURL: URL, expectedState: String) throws -> String {
        let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { queryItems.first { $0.name == name }?.value }

        if value("error") != nil { throw SpotifyError.loginDenied }
        guard value("state") == expectedState, let code = value("code"), !code.isEmpty else {
            throw SpotifyError.invalidCallback
        }
        return code
    }

    func exchange(code: String, codeVerifier: String) async throws -> SpotifyTokens {
        try await requestTokens(form: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": SpotifyConfig.redirectURI,
            "client_id": clientID,
            "code_verifier": codeVerifier,
        ], previous: nil)
    }

    func refresh(_ tokens: SpotifyTokens) async throws -> SpotifyTokens {
        try await requestTokens(form: [
            "grant_type": "refresh_token",
            "refresh_token": tokens.refreshToken,
            "client_id": clientID,
        ], previous: tokens)
    }

    private func requestTokens(form: [String: String], previous: SpotifyTokens?) async throws -> SpotifyTokens {
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = Data((body.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await urlSession.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 200 else {
            // 400 from the token endpoint means the code or refresh token is no longer valid.
            throw statusCode == 400 ? SpotifyError.sessionExpired : SpotifyError.requestFailed(statusCode: statusCode)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let tokenResponse = try decoder.decode(SpotifyTokenResponse.self, from: data)
        // Spotify doesn't always send a new refresh token or scope list; keep the old ones if so.
        guard let refreshToken = tokenResponse.refreshToken ?? previous?.refreshToken else {
            throw SpotifyError.invalidCallback
        }
        return SpotifyTokens(
            accessToken: tokenResponse.accessToken,
            refreshToken: refreshToken,
            expiresAt: .now.addingTimeInterval(TimeInterval(tokenResponse.expiresIn)),
            scope: tokenResponse.scope ?? previous?.scope
        )
    }
}
