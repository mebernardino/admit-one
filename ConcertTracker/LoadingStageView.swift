import SwiftUI

/// What the app is doing while it finds concerts. Each stage has its own message
/// and its own animation on the loading screen.
enum LoadingStage: Equatable {
    case gettingReady
    case readingArtists
    case readingLibrary
    /// Only the first time, or once the saved lookups expire.
    case learningGenres(done: Int, total: Int)
    case findingConcerts(area: String)
    case lookingAhead

    /// Which animation plays. The genre count going up keeps the same scene, so its
    /// animation carries on instead of starting over with every artist.
    enum Scene: Hashable {
        case ticketPrinter, equalizer, floatingNotes, genreShuffle, radarPin, calendarFlip
    }

    var scene: Scene {
        switch self {
        case .gettingReady: .ticketPrinter
        case .readingArtists: .equalizer
        case .readingLibrary: .floatingNotes
        case .learningGenres: .genreShuffle
        case .findingConcerts: .radarPin
        case .lookingAhead: .calendarFlip
        }
    }

    var message: String {
        switch self {
        case .gettingReady:
            "Getting ready…"
        case .readingArtists:
            "Reading your Spotify artists…"
        case .readingLibrary:
            "Reading your liked songs and playlists…"
        case .learningGenres(let done, let total):
            "Learning your favorite genres (\(done) of \(total))…\nThis is only slow the first time."
        case .findingConcerts(let area):
            "Finding concerts: \(area)…"
        case .lookingAhead:
            "Looking further ahead for your favorite artists…"
        }
    }
}

/// The loading screen: an animation for the current stage, with its message below.
/// Moving to the next stage cross-fades to its animation. The animations are drawn in
/// one color, the text color: black in light mode and white in dark mode.
struct LoadingStageView: View {
    let stage: LoadingStage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 24) {
            scene
                .frame(height: 150)
                .id(stage.scene)
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                // Only the animation cross-fades; fading the message too drew the old
                // and new messages on top of each other.
                .animation(.easeInOut(duration: 0.4), value: stage.scene)
                .accessibilityHidden(true)
            Text(stage.message)
                .font(TicketFont.printed(size: 15, relativeTo: .body))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var scene: some View {
        // With Reduce Motion on, each scene holds still on its first frame.
        switch stage {
        case .gettingReady: TicketPrinterScene(isPaused: reduceMotion)
        case .readingArtists: EqualizerScene(isPaused: reduceMotion)
        case .readingLibrary: FloatingNotesScene(isPaused: reduceMotion)
        case .learningGenres(let done, let total): GenreShuffleScene(done: done, total: total, isPaused: reduceMotion)
        case .findingConcerts: RadarPinScene(isPaused: reduceMotion)
        case .lookingAhead: CalendarFlipScene(isPaused: reduceMotion)
        }
    }
}

/// How far through a repeating cycle of `period` seconds the time `seconds` is, from 0 up to 1.
private func cycleProgress(_ seconds: TimeInterval, period: TimeInterval, offset: Double = 0) -> Double {
    let value = seconds / period + offset
    return value - value.rounded(.down)
}

/// Getting ready: tickets print out of a ticket machine's slot.
private struct TicketPrinterScene: View {
    let isPaused: Bool
    private static let period: TimeInterval = 1.6

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let progress = isPaused ? 0.6 : cycleProgress(seconds, period: Self.period)
            let printed = min(progress / 0.7, 1)
            let eased = 1 - pow(1 - printed, 3)
            VStack(spacing: 0) {
                Capsule()
                    .fill(Color(.systemGray3))
                    .frame(width: 150, height: 14)
                    .overlay(Capsule().fill(.black).frame(width: 120, height: 4))
                ZStack(alignment: .top) {
                    MiniTicket()
                        .offset(y: -84 + 90 * eased)
                        .opacity(progress > 0.85 ? (1 - progress) / 0.15 : 1)
                }
                .frame(width: 150, height: 110, alignment: .top)
                .clipped()
            }
        }
    }

    private struct MiniTicket: View {
        var body: some View {
            VStack(spacing: 4) {
                Text("ADMIT ONE")
                    .font(TicketFont.printed(size: 11, bold: true))
                    .tracking(2)
                Text("★ ★ ★")
                    .font(.caption2)
            }
            .foregroundStyle(Color.appBackground)
            .frame(width: 116, height: 78)
            .background(.primary, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.appBackground.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])).padding(5))
        }
    }
}

/// Reading Spotify artists: equalizer bars bouncing to a beat.
private struct EqualizerScene: View {
    let isPaused: Bool
    private static let barCount = 7

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 7) {
                ForEach(0..<Self.barCount, id: \.self) { bar in
                    let speed = 4.0 + Double(bar % 3) * 1.7
                    let level = abs(sin(seconds * speed + Double(bar) * 0.9))
                    Capsule()
                        .fill(.primary)
                        .frame(width: 16, height: 18 + 100 * level)
                }
            }
            .frame(height: 130, alignment: .bottom)
        }
    }
}

/// Reading liked songs and playlists: hearts and music notes floating up.
private struct FloatingNotesScene: View {
    let isPaused: Bool
    private static let count = 8
    private static let period: TimeInterval = 2.4

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<Self.count, id: \.self) { index in
                    let progress = cycleProgress(seconds, period: Self.period, offset: Double(index) / Double(Self.count))
                    let drift = sin(progress * 2 * .pi + Double(index)) * 14
                    Image(systemName: index.isMultiple(of: 2) ? "heart.fill" : "music.note")
                        .font(.system(size: index.isMultiple(of: 3) ? 30 : 22, weight: .bold))
                        .foregroundStyle(.primary)
                        // Mixes up which column each one rises in, so they don't line up diagonally.
                        .offset(x: (Double((index * 5) % Self.count) - 3.5) * 24 + drift, y: 65 - 130 * progress)
                        .opacity(sin(progress * .pi))
                }
            }
        }
    }
}

/// Learning favorite genres: genre tags shuffling through, over a bar that fills
/// as each artist is looked up.
private struct GenreShuffleScene: View {
    let done: Int
    let total: Int
    let isPaused: Bool
    private static let genres = ["R&B", "Pop", "Rock", "Hip-Hop", "Indie", "Jazz", "Country", "EDM", "Soul", "Alternative"]

    var body: some View {
        VStack(spacing: 22) {
            TimelineView(.animation(paused: isPaused)) { context in
                let step = Int(context.date.timeIntervalSinceReferenceDate / 0.7)
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { slot in
                        let index = (step + slot * 3) % Self.genres.count
                        Text(Self.genres[index])
                            .font(TicketFont.headline(size: 20))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(Color.appBackground)
                            .padding(.horizontal, 10)
                            .padding(.top, 6)
                            .padding(.bottom, 3)
                            .background(.primary, in: Capsule())
                            .id(index)
                            .transition(.push(from: .bottom))
                    }
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.7), value: step)
            }
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .tint(.primary)
                .frame(width: 180)
        }
    }
}

/// Finding concerts: a map pin bouncing while radar rings spread out around it.
private struct RadarPinScene: View {
    let isPaused: Bool
    private static let ringCount = 3
    private static let period: TimeInterval = 1.8

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<Self.ringCount, id: \.self) { ring in
                    let progress = cycleProgress(seconds, period: Self.period, offset: Double(ring) / Double(Self.ringCount))
                    Ellipse()
                        .stroke(.primary, lineWidth: 2)
                        .frame(width: 30 + 180 * progress, height: (30 + 180 * progress) * 0.4)
                        .opacity(1 - progress)
                        .offset(y: 40)
                }
                Image(systemName: "mappin")
                    .font(.system(size: 52, weight: .bold))
                    .foregroundStyle(.primary)
                    .offset(y: 14 - abs(sin(seconds * 3)) * 22)
            }
        }
    }
}

/// Looking further ahead: calendar pages flipping forward through the months.
private struct CalendarFlipScene: View {
    let isPaused: Bool
    /// Counting from when the scene appears, so the first page is this month.
    @State private var startDate = Date.now
    private static let period: TimeInterval = 0.9

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { context in
            let seconds = context.date.timeIntervalSince(startDate)
            let pagesTurned = isPaused ? 0 : Int(seconds / Self.period)
            let progress = isPaused ? 0 : cycleProgress(seconds, period: Self.period)
            let turn = max(0, (progress - 0.6) / 0.4)
            let thisMonth = Calendar.current.component(.month, from: .now) - 1
            ZStack {
                CalendarPage(monthIndex: thisMonth + pagesTurned + 1)
                CalendarPage(monthIndex: thisMonth + pagesTurned)
                    .rotation3DEffect(.degrees(-100 * turn), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.5)
                    .opacity(turn > 0.9 ? 0 : 1)
            }
        }
    }

    private struct CalendarPage: View {
        let monthIndex: Int

        var body: some View {
            let months = Calendar.current.shortMonthSymbols
            VStack(spacing: 0) {
                Text(months[monthIndex % months.count].uppercased())
                    .font(TicketFont.headline(size: 22))
                    .foregroundStyle(Color.appBackground)
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(.primary)
                Text("1")
                    .font(TicketFont.headline(size: 56))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.appBackground)
            }
            .frame(width: 110, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary, lineWidth: 2))
        }
    }
}
