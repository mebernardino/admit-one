import Foundation
import Testing
@testable import ConcertTracker

struct PKCETests {
    @Test func challengeMatchesTheRFC7636Example() {
        // Test vector from RFC 7636, Appendix B.
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        #expect(PKCE.challenge(for: verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func verifierIsURLSafeAndLongEnough() {
        let verifier = PKCE.makeVerifier()
        #expect(verifier.count >= 43)
        #expect(verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(PKCE.makeVerifier() != verifier)
    }
}

struct SpotifyCallbackTests {
    @Test func extractsCodeWhenStateMatches() throws {
        let url = URL(string: "concerttracker://callback?code=abc123&state=xyz")!
        #expect(try SpotifyAuthService.authorizationCode(from: url, expectedState: "xyz") == "abc123")
    }

    @Test func rejectsMismatchedState() {
        let url = URL(string: "concerttracker://callback?code=abc123&state=attacker")!
        #expect(throws: SpotifyError.invalidCallback) {
            try SpotifyAuthService.authorizationCode(from: url, expectedState: "xyz")
        }
    }

    @Test func reportsDeniedLogin() {
        let url = URL(string: "concerttracker://callback?error=access_denied&state=xyz")!
        #expect(throws: SpotifyError.loginDenied) {
            try SpotifyAuthService.authorizationCode(from: url, expectedState: "xyz")
        }
    }
}

struct TopArtistsDecodingTests {
    @Test func decodesArtistsAndPicksAListSizedImage() throws {
        let json = """
        {"items": [{
            "id": "a1", "name": "Phoebe Bridgers", "genres": ["indie folk", "indie rock"],
            "images": [
                {"url": "https://i.scdn.co/image/large", "width": 640, "height": 640},
                {"url": "https://i.scdn.co/image/medium", "width": 320, "height": 320},
                {"url": "https://i.scdn.co/image/small", "width": 160, "height": 160}
            ]
        }]}
        """
        let artists = try JSONDecoder().decode(TopArtistsResponse.self, from: Data(json.utf8)).items
        #expect(artists == [Artist(
            id: "a1",
            name: "Phoebe Bridgers",
            genres: ["indie folk", "indie rock"],
            imageURL: URL(string: "https://i.scdn.co/image/small")
        )])
    }

    @Test func toleratesMissingGenresAndImages() throws {
        let json = #"{"items": [{"id": "a2", "name": "New Artist"}]}"#
        let artist = try #require(try JSONDecoder().decode(TopArtistsResponse.self, from: Data(json.utf8)).items.first)
        #expect(artist.genres.isEmpty)
        #expect(artist.imageURL == nil)
    }
}
