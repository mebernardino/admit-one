import AuthenticationServices
import SwiftUI

struct LoginView: View {
    @Environment(SpotifySession.self) private var spotifySession
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    @State private var isSigningIn = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            // The app icon, so the first screen shows the app's own logo.
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 120, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text("ADMIT ONE")
                    .font(TicketFont.printed(size: 34, relativeTo: .largeTitle, bold: true))
                    .tracking(6)
                Text("Find concerts near you by the artists you actually listen to.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Spacer()

            if let loginNotice = spotifySession.loginNotice, errorMessage == nil {
                Text(loginNotice)
                    .font(.callout)
                    .multilineTextAlignment(.center)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button(action: signIn) {
                Group {
                    if isSigningIn {
                        ProgressView()
                    } else {
                        Text("Log in with Spotify")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
            }
            .inkProminentButton()
            .disabled(isSigningIn)

            Text("We only read which artists you listen to. Nothing is posted to your account.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appBackground()
    }

    private func signIn() {
        isSigningIn = true
        errorMessage = nil
        Task {
            defer { isSigningIn = false }
            do {
                try await spotifySession.signIn { loginURL in
                    try await webAuthenticationSession.authenticate(
                        using: loginURL,
                        callbackURLScheme: SpotifyConfig.callbackScheme
                    )
                }
            } catch ASWebAuthenticationSessionError.canceledLogin {
                // The user closed the login sheet; nothing to report.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

#Preview {
    LoginView()
        .environment(SpotifySession())
}
