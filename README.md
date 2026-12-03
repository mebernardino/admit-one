# Admit One

An iPhone app that finds upcoming concerts near you by the artists you actually listen to on Spotify, filtered by distance, dates, and budget, plus shows in your favorite genres. See [PLAN.md](PLAN.md) for what's done and what's next.

## Requirements

- A Mac with Xcode 27 or newer and the iOS simulator platform (`xcodebuild -downloadPlatform iOS`)
- A Spotify developer app (developer.spotify.com/dashboard) with:
  - Redirect URI `concerttracker://callback`
  - **Web API** enabled
  - Your Spotify account (and any testers) added under **User Management**. Development Mode allows 5 users, and the app owner needs Spotify Premium.
- A free Ticketmaster API key (developer.ticketmaster.com → My Apps → Consumer Key)
- A free setlist.fm API key (setlist.fm/settings/api), for setlists on the event detail screen

## Setup

1. Copy the secrets template and put your Spotify Client ID, Ticketmaster key, and setlist.fm key in it, each on the same line as its name. `Config/Secrets.xcconfig` is git-ignored, so keys never get committed.

   ```bash
   cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig
   ```

2. Open `ConcertTracker.xcodeproj` in Xcode.

## Run

- **Simulator:** pick an iPhone simulator in Xcode's toolbar and press **Run** (⌘R).
- **Your iPhone:**
  1. Sign in to Xcode with your Apple ID (Xcode → Settings → Accounts). A free account works.
  2. Connect and unlock the phone, tap **Trust This Computer**, and turn on **Developer Mode** (Settings → Privacy & Security).
  3. Select the **ConcertTracker** target → **Signing & Capabilities** and choose your personal team. Xcode writes the team ID into the project file; move it to `DEVELOPMENT_TEAM` in `Config/Secrets.xcconfig` instead so it isn't committed.
  4. Pick your phone in the toolbar and press **Run**.
  5. The first time, trust the app on the phone: Settings → General → VPN & Device Management → your Apple ID → Trust.

  With a free Apple ID the install expires after 7 days; just run it from Xcode again.

## Test

```bash
xcodebuild test -project ConcertTracker.xcodeproj -scheme ConcertTracker -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

Or press ⌘U in Xcode.

## Credits

US state outlines (`ConcertTracker/USStateOutlines.json`) are simplified from US Census Bureau boundary data (public domain), via the [PublicaMundi MappingAPI](https://github.com/PublicaMundi/MappingAPI) project's `us-states.json`.
