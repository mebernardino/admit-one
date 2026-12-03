import Foundation

/// How much the user listens to one artist, gathered from their Spotify.
struct ArtistSignals: Codable, Equatable {
    var displayName: String
    /// Rank in the user's top artists (1 = most played), by time range.
    var topRanks: [SpotifyAPI.TimeRange: Int] = [:]
    var isFollowed = false
    var likedSongs = 0
    /// Liked songs added in the last `ListeningScore.recentDays` days.
    var recentlyLikedSongs = 0
    /// Songs by this artist across the user's own playlists.
    var playlistSongs = 0
    /// When the user most recently liked one of their songs.
    var lastLikedAt: Date?
    /// Titles of liked songs they're on, theirs or featuring them, as `SongTitle.normalized` keys.
    var likedSongTitles: Set<String> = []
    /// Liked songs they're on, theirs or featuring them, as Spotify shows them, newest
    /// first, once each. Only their own songs count toward `likedSongs` and the score.
    var songsYouLiked: [LikedSong] = []
    /// How many of the user's top 50 songs are theirs, by time range.
    var topTrackCounts: [SpotifyAPI.TimeRange: Int] = [:]
    /// Albums of theirs the user saved to their library.
    var savedAlbums = 0
    /// How many of the user's last 50 plays were their songs.
    var recentPlays = 0

    /// In the user's top artists for any time range.
    var isFavorite: Bool { !topRanks.isEmpty }

    /// Played often enough lately to count; one or two plays could be a shuffle.
    var hasRecentPlays: Bool { recentPlays >= ListeningScore.minimumRecentPlays }

    /// Shows signs of current listening: recent top artists or songs, or recent plays.
    var isListeningLately: Bool {
        topRanks[.lastMonth] != nil || topRanks[.lastSixMonths] != nil
            || (topTrackCounts[.lastMonth] ?? 0) > 0 || (topTrackCounts[.lastSixMonths] ?? 0) > 0
            || hasRecentPlays
    }
}

extension ArtistSignals {
    /// Adds a song to their liked songs list unless it's already there (a remaster
    /// counts as the same song).
    fileprivate mutating func listLikedSong(_ song: LikedSong) {
        if likedSongTitles.insert(SongTitle.normalized(song.title)).inserted {
            songsYouLiked.append(song)
        }
    }
}

/// A liked song an artist is on.
struct LikedSong: Codable, Equatable, Hashable {
    let title: String
    /// The song's main artist when this artist is only featured on it; nil for their own song.
    var featuredOnSongBy: String?
}

/// Every artist the user listens to, keyed by `ArtistName.normalized` name.
typealias ListeningProfile = [String: ArtistSignals]

extension ListeningProfile {
    /// Adds to an artist's signals, creating an entry the first time they're seen.
    mutating func update(_ artistName: String, _ change: (inout ArtistSignals) -> Void) {
        let key = ArtistName.normalized(artistName)
        var signals = self[key] ?? ArtistSignals(displayName: artistName)
        change(&signals)
        self[key] = signals
    }

    /// Credits a liked song to its main artist, and lists it under each featured artist
    /// too. A feature adds nothing to an artist's score, so someone the user only
    /// hears as a guest isn't recommended.
    mutating func addLikedSong(_ item: SavedTracksResponse.Item, recentCutoff: Date) {
        guard let track = item.track, let artistName = track.mainArtistName else { return }
        let likedAt = item.addedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
        update(artistName) {
            $0.likedSongs += 1
            if let likedAt, likedAt >= recentCutoff { $0.recentlyLikedSongs += 1 }
            if let likedAt, likedAt > ($0.lastLikedAt ?? .distantPast) { $0.lastLikedAt = likedAt }
            if let title = track.name { $0.listLikedSong(LikedSong(title: title)) }
        }
        guard let title = track.name else { return }
        for featured in track.featuredArtistNames {
            update(featured) { $0.listLikedSong(LikedSong(title: title, featuredOnSongBy: artistName)) }
        }
    }
}

/// A show picked for the user, with how strongly it matches their listening and why.
struct RecommendedConcert: Identifiable, Equatable {
    let concert: Concert
    let score: Double
    let reason: String
    /// By an artist the user used to play a lot but hasn't lately.
    let isRevisit: Bool

    var id: String { concert.id }
}

/// An approximation of how Spotify ranks Live Events for a listener: heavy,
/// recent listening counts most; liked songs, playlists, and follows add to it.
/// Spotify doesn't publish its formula, so these weights are our own estimate.
enum ListeningScore {
    static let recentDays = 90
    /// Plays among the last 50 that it takes for recent plays to count.
    static let minimumRecentPlays = 3
    /// How many recent plays Spotify lets apps see.
    static let recentPlaysWindow = 50
    /// Liked songs older than this suggest an artist the user has moved on from.
    static let revisitAfterDays = 365
    static let minimumLikedSongsToRevisit = 3

    // Points for being #1 in top artists; lower ranks get proportionally less.
    private static let topRankPoints: [SpotifyAPI.TimeRange: Double] = [
        .lastMonth: 100, .lastSixMonths: 70, .allTime: 40,
    ]
    private static let topListLength = 50.0
    private static let pointsPerLikedSong = 4.0, maxLikedSongs = 20
    private static let pointsPerRecentLike = 5.0, maxRecentLikes = 10
    private static let pointsPerPlaylistSong = 2.0, maxPlaylistSongs = 20
    /// Playlist songs it takes to count when the artist has no other signal; one
    /// or two could be anything, like a song added to someone else's mix.
    static let minimumPlaylistSongsAlone = 3
    private static let followPoints = 25.0
    // Points per song of theirs in the user's top songs; at most 5 songs count per range.
    private static let topTrackPoints: [SpotifyAPI.TimeRange: Double] = [
        .lastMonth: 12, .lastSixMonths: 8, .allTime: 5,
    ]
    private static let maxTopTracksPerRange = 5
    private static let pointsPerSavedAlbum = 10.0, maxSavedAlbums = 3
    private static let pointsPerRecentPlay = 6.0, maxRecentPlays = 10
    /// An opening act matters less than the headliner.
    static let openerFactor = 0.5

    static func score(_ signals: ArtistSignals) -> Double {
        var total = 0.0
        for (range, rank) in signals.topRanks {
            total += (topRankPoints[range] ?? 0) * (topListLength + 1 - Double(rank)) / topListLength
        }
        total += pointsPerLikedSong * Double(min(signals.likedSongs, maxLikedSongs))
        total += pointsPerRecentLike * Double(min(signals.recentlyLikedSongs, maxRecentLikes))
        if signals.isFollowed { total += followPoints }
        for (range, count) in signals.topTrackCounts {
            total += (topTrackPoints[range] ?? 0) * Double(min(count, maxTopTracksPerRange))
        }
        total += pointsPerSavedAlbum * Double(min(signals.savedAlbums, maxSavedAlbums))
        if signals.hasRecentPlays {
            total += pointsPerRecentPlay * Double(min(signals.recentPlays, maxRecentPlays))
        }
        if total == 0 && signals.playlistSongs < minimumPlaylistSongsAlone { return 0 }
        return total + pointsPerPlaylistSong * Double(min(signals.playlistSongs, maxPlaylistSongs))
    }

    /// The single most convincing reason, in the order a listener would care about.
    static func reason(_ signals: ArtistSignals) -> String {
        let tracks = signals.topTrackCounts
        if let rank = signals.topRanks[.lastMonth] { return "#\(rank) in your top artists this month" }
        if signals.hasRecentPlays { return "You played \(songs(signals.recentPlays)) in your last \(recentPlaysWindow) plays" }
        if let count = tracks[.lastMonth], count > 0 { return "\(topSongs(count)) this month" }
        if let rank = signals.topRanks[.lastSixMonths] { return "#\(rank) in your top artists (6 months)" }
        if let count = tracks[.lastSixMonths], count > 0 { return "\(topSongs(count)) (6 months)" }
        if let rank = signals.topRanks[.allTime] { return "#\(rank) in your all-time top artists" }
        if let count = tracks[.allTime], count > 0 { return "\(topSongs(count)) of all time" }
        if signals.recentlyLikedSongs > 0 { return "You liked \(songs(signals.recentlyLikedSongs)) in the last 3 months" }
        if signals.savedAlbums > 0 { return signals.savedAlbums == 1 ? "You saved 1 of their albums" : "You saved \(signals.savedAlbums) of their albums" }
        if signals.likedSongs > 0 { return "You've liked \(songs(signals.likedSongs))" }
        if signals.playlistSongs > 0 { return "In your playlists \(times(signals.playlistSongs))" }
        return "You follow them"
    }

    /// True for artists the user used to play a lot but hasn't lately: in their
    /// all-time top artists but not their recent ones, or with several liked
    /// songs that were all liked over a year ago. Anyone with signs of current
    /// listening (recent top artists or songs, or 3+ recent plays) is excluded.
    static func isRevisit(_ signals: ArtistSignals, now: Date = .now) -> Bool {
        guard !signals.isListeningLately else { return false }
        if signals.topRanks[.allTime] != nil { return true }
        guard signals.topRanks.isEmpty, signals.likedSongs >= minimumLikedSongsToRevisit,
              let lastLikedAt = signals.lastLikedAt,
              let cutoff = Calendar.current.date(byAdding: .day, value: -revisitAfterDays, to: now)
        else { return false }
        return lastLikedAt < cutoff
    }

    static func revisitReason(_ signals: ArtistSignals) -> String {
        if let rank = signals.topRanks[.allTime] { return "#\(rank) all-time, but not in your recent top artists" }
        return "You liked \(songs(signals.likedSongs)) over a year ago"
    }

    /// Scores a show by its best-matching performer. Returns nil if no performer
    /// is someone the user listens to.
    static func recommendation(for concert: Concert, profile: ListeningProfile, now: Date = .now) -> RecommendedConcert? {
        var best: (score: Double, reason: String, isRevisit: Bool)?
        let eventName = ArtistName.normalized(concert.name)
        for (index, performer) in concert.performerNames.enumerated() {
            let performerName = ArtistName.normalized(performer)
            // A score of 0 means too little listening to count, like one or two recent plays.
            guard let signals = profile[performerName], ListeningScore.score(signals) > 0 else { continue }
            // Co-headliners are listed after the first act but named in the title,
            // like "Knocked Loose & Denzel Curry".
            let isHeadliner = index == 0 || eventName.contains(performerName)
            let score = score(signals) * (isHeadliner ? 1 : openerFactor)
            if score > (best?.score ?? -1) {
                let isRevisit = isRevisit(signals, now: now)
                let why = isRevisit ? revisitReason(signals) : reason(signals)
                best = (score, "\(isHeadliner ? "" : "Opening: ")\(signals.displayName) · \(why)", isRevisit)
            }
        }
        return best.map { RecommendedConcert(concert: concert, score: $0.score, reason: $0.reason, isRevisit: $0.isRevisit) }
    }

    private static func songs(_ count: Int) -> String { count == 1 ? "1 of their songs" : "\(count) of their songs" }
    private static func times(_ count: Int) -> String { count == 1 ? "once" : "\(count) times" }
    private static func topSongs(_ count: Int) -> String { count == 1 ? "1 of your top songs" : "\(count) of your top songs" }
}
