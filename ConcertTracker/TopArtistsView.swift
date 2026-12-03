import SwiftUI

struct TopArtistsView: View {
    private enum LoadState {
        case loading
        case loaded([Artist])
        case failed(String)
    }

    @Environment(SpotifySession.self) private var spotifySession
    @State private var loadState = LoadState.loading
    @State private var timeRange = SpotifyAPI.TimeRange.lastSixMonths

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .appBackground()
            .ticketNavigationTitle("Top Artists")
            .safeAreaInset(edge: .top) {
                Picker("Time range", selection: $timeRange) {
                    ForEach(SpotifyAPI.TimeRange.allCases) { range in
                        Text(range.label.uppercased()).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .appBarBackground()
            }
            .task(id: timeRange) { await loadArtists() }
    }

    @ViewBuilder
    private var content: some View {
        switch loadState {
        case .loading:
            ProgressView {
                Text("Loading your top artists…")
                    .font(TicketFont.printed(size: 15, relativeTo: .body))
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Load Artists", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await loadArtists() } }
                    .inkProminentButton()
            }
        case .loaded(let artists) where artists.isEmpty:
            ContentUnavailableView(
                "No Top Artists Yet",
                systemImage: "music.note.list",
                description: Text("Spotify needs some listening history first. Play some music and check back later.")
            )
        case .loaded(let artists):
            List {
                Section {
                    ForEach(Array(artists.enumerated()), id: \.element.id) { index, artist in
                        ArtistRow(rank: index + 1, artist: artist)
                    }
                } footer: {
                    Text("Shows by these artists rank highest in \"Recommended For You\" on the concerts screen.")
                        .font(TicketFont.printed(size: 13, relativeTo: .footnote))
                }
            }
            .refreshable { await loadArtists() }
        }
    }

    private func loadArtists() async {
        loadState = .loading
        do {
            loadState = .loaded(try await SpotifyAPI(session: spotifySession).topArtists(limit: 50, timeRange: timeRange))
        } catch is CancellationError {
            // The view went away mid-load; nothing to show.
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }
}

struct ArtistRow: View {
    let rank: Int
    let artist: Artist

    var body: some View {
        HStack(spacing: 14) {
            // In the headers' tall print, like the big date on a ticket.
            Text("\(rank)")
                .font(TicketFont.headline(size: 22, relativeTo: .title3))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 30)

            AsyncImage(url: artist.imageURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.fill")
                    .foregroundStyle(.secondary)
            }
            .frame(width: 56, height: 56)
            .background(.quaternary)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                // Set like the artists' names on tickets.
                Text(artist.name.uppercased())
                    .font(TicketFont.headline(size: 22, relativeTo: .headline))
                if !artist.genres.isEmpty {
                    Text(artist.genres.prefix(3).joined(separator: " · "))
                        .font(TicketFont.printed(size: 14, relativeTo: .subheadline))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Artist row") {
    List {
        ArtistRow(rank: 1, artist: Artist(id: "1", name: "Phoebe Bridgers", genres: ["indie folk", "indie rock"], imageURL: nil))
    }
}
