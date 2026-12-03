import Foundation
import Observation

/// Keeps track of whether the user is logged in to Spotify and hands out
/// fresh access tokens, refreshing them when they expire.
@Observable
final class SpotifySession {
    private static let tokensAccount = "spotifyTokens"

    private(set) var isSignedIn: Bool
    /// Explains why the user has to log in again, if they do.
    private(set) var loginNotice: String?
    private var tokens: SpotifyTokens?
    private let keychain: KeychainStore

    init(keychain: KeychainStore = KeychainStore(service: "ConcertTracker")) {
        self.keychain = keychain
        var savedTokens = keychain.data(for: Self.tokensAccount)
            .flatMap { try? JSONDecoder().decode(SpotifyTokens.self, from: $0) }
        var notice: String?
        if let tokens = savedTokens, !tokens.hasAllRequiredScopes {
            // The app now asks for more permissions than this saved login has.
            savedTokens = nil
            keychain.delete(account: Self.tokensAccount)
            notice = "Please log in again so the app can also use your recently played songs."
        }
        tokens = savedTokens
        isSignedIn = savedTokens != nil
        loginNotice = notice
    }

    /// Runs the Spotify login flow. `authenticate` opens Spotify's login page
    /// and returns the URL Spotify redirects back to.
    func signIn(authenticate: (URL) async throws -> URL) async throws {
        let authService = try makeAuthService()
        let verifier = PKCE.makeVerifier()
        let state = UUID().uuidString
        let loginURL = authService.authorizationURL(codeChallenge: PKCE.challenge(for: verifier), state: state)

        let callbackURL = try await authenticate(loginURL)
        let code = try SpotifyAuthService.authorizationCode(from: callbackURL, expectedState: state)
        store(try await authService.exchange(code: code, codeVerifier: verifier))
    }

    func signOut() {
        tokens = nil
        isSignedIn = false
        keychain.delete(account: Self.tokensAccount)
    }

    func validAccessToken() async throws -> String {
        guard let tokens else { throw SpotifyError.sessionExpired }
        guard tokens.isExpired else { return tokens.accessToken }
        // Requests run at the same time, and Spotify may replace the refresh token on
        // each refresh, so they all wait on one refresh instead of each starting their own.
        if let refreshInProgress { return try await refreshInProgress.value }

        let refresh = Task {
            defer { refreshInProgress = nil }
            do {
                let refreshed = try await makeAuthService().refresh(tokens)
                store(refreshed)
                return refreshed.accessToken
            } catch SpotifyError.sessionExpired {
                signOut()
                throw SpotifyError.sessionExpired
            }
        }
        refreshInProgress = refresh
        return try await refresh.value
    }

    @ObservationIgnored private var refreshInProgress: Task<String, Error>?

    private func makeAuthService() throws -> SpotifyAuthService {
        guard let clientID = SpotifyConfig.clientID else { throw SpotifyError.missingClientID }
        return SpotifyAuthService(clientID: clientID)
    }

    private func store(_ newTokens: SpotifyTokens) {
        tokens = newTokens
        isSignedIn = true
        loginNotice = nil
        if let data = try? JSONEncoder().encode(newTokens) {
            keychain.save(data, for: Self.tokensAccount)
        }
    }
}
