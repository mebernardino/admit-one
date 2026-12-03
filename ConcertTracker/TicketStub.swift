import SwiftUI

/// A show drawn as a concert ticket: the show on the main part, then a perforated
/// tear line, then a stub with the date. After the show, the ticket is grayed out
/// and its stub is darker. An artist with several shows gets a stack with one
/// ticket per show, whose stub counts the shows.
struct TicketStub: View {
    private enum Stub {
        case date(Concert)
        case showCount(Int)
    }

    private let imageURL: URL?
    private let title: String
    private let reason: String?
    private let status: ShowStatus?
    private let locationText: String?
    private let priceRange: PriceRange?
    private let genre: String?
    /// The show to look up on other ticket sites when there's no price.
    private let concert: Concert
    private let stub: Stub
    private let isUsed: Bool
    private let color: Color
    private let paperSeed: UInt64

    static let stubWidth: CGFloat = 78
    /// Every ticket is at least this tall, so one-show and several-show tickets match.
    private static let minimumHeight: CGFloat = 170

    /// One show. `isUsed` means it has happened.
    init(concert: Concert, reason: String? = nil, status: ShowStatus? = nil, isUsed: Bool = false) {
        imageURL = concert.imageURL
        title = concert.name
        self.reason = reason
        self.status = status
        locationText = concert.locationText
        priceRange = concert.priceRange
        genre = concert.genre
        self.concert = concert
        stub = .date(concert)
        self.isUsed = isUsed
        let artist = concert.performerNames.first ?? concert.name
        color = TicketColor.forArtist(artist)
        paperSeed = PaperTexture.seed(forArtist: artist)
    }

    /// An artist's several shows, drawn as a stack.
    init(group: ConcertGroup) {
        imageURL = group.first.imageURL
        title = group.title
        reason = group.reason
        status = nil
        locationText = group.locationText
        priceRange = group.priceRange
        genre = group.first.genre
        concert = group.first
        stub = .showCount(group.concerts.count)
        isUsed = false
        color = TicketColor.forArtist(group.artistName)
        paperSeed = PaperTexture.seed(forArtist: group.artistName)
    }

    var body: some View {
        HStack(spacing: 0) {
            mainPart
            Perforation()
            stubPart
        }
        .frame(minHeight: Self.minimumHeight)
        // In the bottom corner beside the price, where it covers nothing and fits whole.
        // Laid over the ticket, so stamping doesn't change the ticket's size.
        .overlay(alignment: .bottomTrailing) {
            if status == .going {
                AdmittedStamp()
                    .padding(.trailing, Self.stubWidth + 14)
                    .padding(.bottom, 16)
                    .transition(.stampDown)
            }
        }
        .ticketCard(color: color, paperSeed: paperSeed, isUsed: isUsed)
    }

    private var mainPart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ADMIT ONE")
                .font(TicketFont.printed(size: 11, relativeTo: .caption2, bold: true))
                .tracking(2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Laid over the line rather than in it, so the tag can't make the ticket taller.
                .overlay(alignment: .trailing) {
                    if status == .interested {
                        InterestedTag()
                    }
                }
            HStack(alignment: .top, spacing: 10) {
                AsyncImage(url: imageURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "music.note")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary)
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)

                Text(title.uppercased())
                    .font(TicketFont.headline(size: 22, relativeTo: .title3))
                    .lineLimit(3)
                    // Without this the list sized the row before the title wrapped, cutting it short.
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let reason {
                Label(reason, systemImage: "sparkles")
                    .font(TicketFont.printed(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let locationText {
                Text(locationText)
                    .font(TicketFont.printed(size: 13))
                    .foregroundStyle(.secondary)
            }
            // There's nothing left to buy once the show is over.
            if !isUsed {
                PriceLine(priceRange: priceRange, genre: genre, concert: concert, status: status)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
    }

    @ViewBuilder
    private var stubPart: some View {
        Group {
            switch stub {
            case .date(let concert):
                StubDate(concert: concert)
            case .showCount(let count):
                VStack(spacing: 2) {
                    Text("\(count)")
                        .font(TicketFont.headline(size: 38, relativeTo: .largeTitle))
                        .monospacedDigit()
                    Text("SHOWS")
                        .font(TicketFont.printed(size: 12, relativeTo: .caption, bold: true))
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .padding(.top, 6)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(count) shows")
            }
        }
        .frame(width: Self.stubWidth)
        .frame(maxHeight: .infinity)
        .foregroundStyle(isShowCount ? TicketColor.stackStubPrinting(on: color) : TicketColor.printing)
        .background(stubBackground)
    }

    private var isShowCount: Bool {
        if case .showCount = stub { return true }
        return false
    }

    /// A stack's stub is a different color from the date stubs so it stands out: cream
    /// in dark mode, and dark ink in light mode, where cream blended into the background.
    private var stubBackground: Color {
        if isUsed { return Color(.systemGray4) }
        return isShowCount ? TicketColor.stackStub : .black.opacity(0.22)
    }
}

/// A small typewriter-printed "★ INTERESTED" in an outlined box, like a mark printed on
/// the ticket, for shows saved as Interested. (Going shows get the ADMITTED stamp.)
private struct InterestedTag: View {
    var body: some View {
        Label("INTERESTED", systemImage: "star.fill")
            .font(TicketFont.printed(size: 10, relativeTo: .caption2, bold: true))
            .tracking(1)
            .labelStyle(InterestedLabelStyle())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(lineWidth: 1.2))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Interested")
    }

    private struct InterestedLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) {
                configuration.icon.imageScale(.small)
                configuration.title
            }
        }
    }
}

/// The date column printed on a stub: NOV / 30 / MON / 8:00 PM.
private struct StubDate: View {
    let concert: Concert

    var body: some View {
        VStack(spacing: 2) {
            if let date = concert.stubDate {
                Text(date.month)
                    .font(TicketFont.printed(size: 12, relativeTo: .caption, bold: true))
                Text(date.day)
                    .font(TicketFont.headline(size: 38, relativeTo: .largeTitle))
                    .monospacedDigit()
                Text(date.weekday)
                    .font(TicketFont.printed(size: 12, relativeTo: .caption, bold: true))
                    .foregroundStyle(.secondary)
                if let time = date.time {
                    Text(time)
                        .font(TicketFont.printed(size: 11, relativeTo: .caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, 4)
                }
            } else {
                Text(concert.displayDate)
                    .font(.caption)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(concert.displayDate)
    }
}

/// A rounded ticket with half-circle notches cut into the top and bottom edges
/// where the stub tears off.
struct TicketShape: Shape {
    static let notchRadius: CGFloat = 9
    let stubWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        let notchX = rect.maxX - stubWidth
        var notches = Path()
        for y in [rect.minY, rect.maxY] {
            notches.addEllipse(in: CGRect(x: notchX - Self.notchRadius, y: y - Self.notchRadius, width: Self.notchRadius * 2, height: Self.notchRadius * 2))
        }
        return Path(roundedRect: rect, cornerRadius: 14).subtracting(notches)
    }
}

/// The dashed tear line between the ticket and its stub.
private struct Perforation: View {
    var body: some View {
        PerforationLine()
            .stroke(.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            .frame(width: 1.5)
            .padding(.vertical, TicketShape.notchRadius + 4)
    }

    private struct PerforationLine: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            return path
        }
    }
}

/// Tickets squish a little while pressed and spring back.
struct TicketPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.5), value: configuration.isPressed)
    }
}

extension View {
    /// The ticket's card: a bold color on textured paper with white printing, notched
    /// shape, a soft shadow, and a faded gray look once it's used.
    fileprivate func ticketCard(color: Color, paperSeed: UInt64, isUsed: Bool) -> some View {
        let shape = TicketShape(stubWidth: TicketStub.stubWidth)
        return foregroundStyle(TicketColor.printing)
            .tint(TicketColor.printing)
            .background {
                color.overlay(PaperTexture(seed: paperSeed))
            }
            .clipShape(shape)
            .contentShape(shape)
            .grayscale(isUsed ? 1 : 0)
            .opacity(isUsed ? 0.6 : 1)
            .shadow(color: .black.opacity(isUsed ? 0 : 0.12), radius: 6, y: 3)
    }

    /// A list row that shows a ticket on its own, with no row background or separator.
    func ticketListRow(leadingInset: CGFloat = 6, trailingInset: CGFloat = 6, bottomInset: CGFloat = 8) -> some View {
        // No scroll transition here: in a List it left every ticket faded and shrunk,
        // not just the ones at the screen's edges.
        listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 8, leading: leadingInset, bottom: bottomInset, trailing: trailingInset))
    }
}

/// Opens a show's details. Tickets are plain buttons rather than navigation links,
/// so the list doesn't add its "›" arrow beside them.
struct OpenConcertAction: Equatable {
    private let open: (ConcertSelection) -> Void

    init(_ open: @escaping (ConcertSelection) -> Void) {
        self.open = open
    }

    func callAsFunction(_ selection: ConcertSelection) {
        open(selection)
    }

    /// The app sets this once, to push onto its one navigation path, so any two are
    /// the same action. Saying so keeps SwiftUI from redrawing every ticket on each update.
    static func == (lhs: OpenConcertAction, rhs: OpenConcertAction) -> Bool { true }
}

extension EnvironmentValues {
    @Entry var openConcert = OpenConcertAction { _ in }
    /// Where shows' pages zoom out from: the main screen's, so a ticket anywhere in it can
    /// grow into its page.
    @Entry var ticketTransition: Namespace.ID?
}

extension View {
    /// Marks a ticket as the place its show's page zooms out of and back into.
    @ViewBuilder
    func ticketTransitionSource(for concertID: String, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedTransitionSource(id: concertID, in: namespace)
        } else {
            self
        }
    }
}
