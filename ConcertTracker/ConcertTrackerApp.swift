import SwiftUI

@main
struct ConcertTrackerApp: App {
    @State private var spotifySession = SpotifySession()
    @State private var preferencesStore = PreferencesStore()
    @State private var savedShowsStore = SavedShowsStore()
    @State private var showReminders = ShowReminders()
    @State private var checkedPricesStore = CheckedPricesStore()
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system

    init() {
        NotificationTaps.shared.startHandling()
        // SwiftUI can't set the font of a segmented picker's labels, so the app's two
        // (Top Artists' time range, and Map / List for states) get the tickets'
        // typewriter print through UIKit, to match the rest of the app.
        if let ticketFont = UIFont(name: "AmericanTypewriter-Bold", size: 12) {
            let scaled = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: ticketFont)
            UISegmentedControl.appearance().setTitleTextAttributes([.font: scaled], for: .normal)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(spotifySession)
                .environment(preferencesStore)
                .environment(savedShowsStore)
                .environment(showReminders)
                .environment(checkedPricesStore)
                .preferredColorScheme(appearance.colorScheme)
                // The ink accent, set here as well as in the build settings: styling the
                // segmented pickers through UIKit in init() made buttons fall back to
                // the system blue.
                .tint(Color("AccentColor"))
                // Keeps reminders matching the Going list, including after a reinstall.
                .task(id: ReminderInputs(shows: savedShowsStore.shows, prices: checkedPricesStore.prices)) {
                    await showReminders.sync(with: savedShowsStore.shows, prices: checkedPricesStore.prices)
                }
        }
    }
}

/// Light or dark mode, or follow the phone's setting.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let storageKey = "appearance"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Match Phone"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil tells SwiftUI to follow the system setting.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Login first, then a one-time filter setup, then the concert list.
struct RootView: View {
    @Environment(SpotifySession.self) private var spotifySession
    @Environment(PreferencesStore.self) private var preferencesStore

    var body: some View {
        if !spotifySession.isSignedIn {
            LoginView()
        } else if !preferencesStore.hasCompletedSetup {
            NavigationStack {
                SearchSettingsView(preferences: preferencesStore.preferences, isInitialSetup: true) {
                    preferencesStore.save($0)
                }
            }
        } else {
            EventsView()
        }
    }
}

/// What reminders are scheduled from: rescheduling whenever a show is saved or a price
/// is checked.
private struct ReminderInputs: Equatable {
    let shows: [SavedShow]
    let prices: [String: CheckedPrice]
}
