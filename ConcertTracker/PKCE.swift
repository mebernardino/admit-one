import CryptoKit
import Foundation

/// Proof Key for Code Exchange (RFC 7636). Lets a phone app log in to Spotify
/// without a client secret: the app sends a hash of a random "verifier" when
/// login starts, then proves it is the same app by sending the verifier itself
/// when it trades the login code for an access token.
enum PKCE {
    static func makeVerifier() -> String {
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        let randomBytes = (0..<32).map { _ in UInt8.random(in: .min ... .max) }
        return Data(randomBytes).base64URLEncodedString()
    }

    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }
}

extension Data {
    /// Base64 with the URL-safe alphabet and no padding, as OAuth requires.
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
