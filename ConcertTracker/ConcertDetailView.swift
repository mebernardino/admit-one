import MapKit
import SwiftUI

/// A show the user tapped, with why it was recommended (if it was).
struct ConcertSelection: Hashable {
    let concert: Concert
    let reason: String?
}

/// A song title with a heart, matching the hearts in the setlist.
private struct LikedSongLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.icon
                .accessibilityHidden(true)
            configuration.title
        }
    }
}

/// Everything about one show: tickets, the venue and how to get there, and
/// what the artist has been playing lately.
struct ConcertDetailView: View {
    private enum SetlistState {
        case loading
        case loaded(Setlist)
        case none
        case failed(String)
    }

    let selection: ConcertSelection
    let profile: ListeningProfile

    @Environment(SavedShowsStore.self) private var savedShows
    @Environment(CheckedPricesStore.self) private var checkedPrices
    @Environment(ShowReminders.self) private var showReminders
    @Environment(\.openURL) private var openURL
    @Environment(\.checkPrice) private var checkPrice
    @State private var setlistState = SetlistState.loading
    @State private var showsAllLikedSongs = false
    @State private var isConfirmingRemoval = false
    @State private var isAskingPaidPrice = false
    @State private var paidPriceText = ""
    /// Goes up each time the show is marked Going, to jolt the ticket as the stamp lands.
    @State private var stampCount = 0

    /// How many liked songs to list before a "Show All" button, so the setlist stays close.
    private static let likedSongsPreviewCount = 5

    /// The show with its saved price as it is now, not as it was when the page opened, so
    /// checking a price from this page updates it right away.
    private var concert: Concert { selection.concert.updatingCheckedPrice(checkedPrices.prices[selection.concert.id]) }
    private var headliner: String { concert.performerNames.first ?? concert.name }
    private var songsYouLiked: [LikedSong] { profile[ArtistName.normalized(headliner)]?.songsYouLiked ?? [] }

    /// The artist's ticket color and paper, which the page's panels are printed on.
    private var paperColor: Color { TicketColor.forArtist(headliner) }
    private var paperSeed: UInt64 { PaperTexture.seed(forArtist: headliner) }

    /// The space between the screen's edge and the ticket and panels.
    private static let pageMargin: CGFloat = 12

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ticket
                panel { plans }
                note { plansFooter }
                panel { header }
                    .padding(.top, 8)
                // The one panel with a band of the artist's color: where you buy tickets.
                section("Tickets") { panel(band: paperColor) { tickets } }
                section("Venue") { panel { venue } }
                if let seatMapURL = concert.seatMapURL {
                    section("Seat Map") {
                        panel {
                            AsyncImage(url: seatMapURL) { image in
                                image.resizable().scaledToFit()
                            } placeholder: {
                                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("Seating chart for \(concert.venueName ?? "the venue")")
                        }
                    }
                }
                if !songsYouLiked.isEmpty {
                    section("Songs You've Liked") {
                        panel { likedSongs }
                        note { Text("Songs by or featuring \(headliner) in your Spotify Liked Songs, newest first.") }
                    }
                }
                section("Recent Setlist") {
                    panel { setlist }
                    note { Text("From setlist.fm. ♥ marks songs you've liked on Spotify.") }
                }
            }
            .padding(.horizontal, Self.pageMargin)
            .padding(.bottom, 24)
        }
        // The tickets' typewriter print for everything that doesn't set its own font.
        .font(TicketFont.printed(size: 16, relativeTo: .body))
        .appBackground()
        .ticketNavigationTitle(headliner)
        .task { await loadSetlist() }
    }

    /// Content printed on the artist's ticket paper.
    private func panel<Content: View>(band: Color? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        PaperPanel(paperSeed: paperSeed, band: band, content: content)
    }

    /// A titled part of the page, headed like the concert list's sections.
    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
                .padding(.horizontal, 4)
            content()
        }
        .padding(.top, 16)
    }

    /// Small print under a panel.
    private func note<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(TicketFont.printed(size: 13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    /// The show as a ticket, which gets stamped ADMITTED when it's marked Going.
    private var ticket: some View {
        TicketStub(concert: concert, reason: selection.reason, status: savedShows.status(of: concert.id), isUsed: concert.hasHappened())
            // The stamp lands, then the ticket jolts down a little as if hit, and springs back.
            .keyframeAnimator(initialValue: CGFloat(1), trigger: stampCount) { content, scale in
                content.scaleEffect(scale)
            } keyframes: { _ in
                LinearKeyframe(1, duration: 0.14)
                CubicKeyframe(0.95, duration: 0.06)
                SpringKeyframe(1, duration: 0.4, spring: .bouncy)
            }
            .padding(.top, 8)
    }

    /// The artist's photo, then the show's details printed like a box-office receipt.
    @ViewBuilder
    private var header: some View {
        AsyncImage(url: concert.imageURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.black.opacity(0.15)
        }
        .frame(height: 180)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)

        TearLine()
        ReceiptRow(label: "Date", value: concert.displayDate)
        if concert.performerNames.count > 1 {
            ReceiptRow(label: "With", value: concert.performerNames.dropFirst().joined(separator: ", "))
        }
    }

    /// Going / Interested stamps. Tapping the inked one again unsaves the show.
    private var plans: some View {
        let currentStatus = savedShows.status(of: concert.id)
        return HStack(spacing: 12) {
            ForEach(Array(ShowStatus.allCases.enumerated()), id: \.element) { index, status in
                let isSelected = currentStatus == status
                StampToggle(
                    title: status.label,
                    systemImage: isSelected ? status.systemImage : status.outlineSystemImage,
                    isOn: isSelected,
                    tilt: index.isMultiple(of: 2) ? -3 : 2.5
                ) {
                    if isSelected {
                        isConfirmingRemoval = true
                    } else {
                        withAnimation(.easeIn(duration: 0.14)) {
                            savedShows.setStatus(status, for: selection)
                        }
                        if status == .going {
                            stampCount += 1
                            askForPaidPrice(afterStamp: true)
                        }
                    }
                }
            }
        }
        // A heavy thud as the ADMITTED stamp lands; a light tick otherwise.
        .sensoryFeedback(trigger: currentStatus) { _, newStatus in
            newStatus == .going ? .impact(weight: .heavy) : .selection
        }
        .confirmationDialog("Remove from My Shows?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                withAnimation { savedShows.setStatus(nil, for: selection) }
            }
        } message: {
            Text(SavedShowsStore.removalWarning)
        }
        .alert("What did you pay?", isPresented: $isAskingPaidPrice) {
            TextField("Ticket price", text: $paidPriceText)
                .keyboardType(.decimalPad)
            Button("Save") {
                savedShows.setPaidPrice(SavedShowsStore.paidPrice(fromTypedText: paidPriceText), for: concert.id)
            }
            .disabled(SavedShowsStore.paidPrice(fromTypedText: paidPriceText) == nil)
            Button("Skip", role: .cancel) {}
        } message: {
            Text("It goes on your ticket in place of the listed price. You can add or change it later under Tickets.")
        }
    }

    /// Asks what the user paid, starting from what they entered before. Just after the
    /// ADMITTED stamp lands, it waits a moment so the stamp is seen first.
    private func askForPaidPrice(afterStamp: Bool = false) {
        paidPriceText = savedShows.paidPrice(of: concert.id).map { String(format: "%g", $0) } ?? ""
        Task {
            if afterStamp { try? await Task.sleep(for: .milliseconds(600)) }
            isAskingPaidPrice = true
        }
    }

    /// Where saved shows go, and when the reminder for a Going show will arrive.
    @ViewBuilder
    private var plansFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Saved shows are in My Shows (the bookmark on the main screen).")
            if savedShows.status(of: concert.id) == .going {
                if showReminders.notificationsDenied {
                    Text("Notifications are off for ADMIT ONE, so there's no reminder.")
                    Button("Turn On in Settings") {
                        if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                    }
                    .font(TicketFont.printed(size: 13, bold: true))
                } else {
                    switch ReminderSchedule.note(for: concert) {
                    case .scheduled(let reminder):
                        Label("We'll remind you \(reminder.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())).", systemImage: "bell")
                    case .tooSoon:
                        Text("This show is less than a day away, so there's no reminder.")
                    case .showHasPassed:
                        // Nothing to remind about once the show is over.
                        EmptyView()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var tickets: some View {
        ReceiptRow(label: "Price", value: concert.priceRange?.fromText(site: concert.priceSource, separator: "on") ?? "Not listed")
        if let site = concert.priceSource, let checked = concert.priceCheckedOn {
            // Prices from other sites stay as they were when checked; Ticketmaster's are live.
            Text("Checked on \(site) \(checked.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())). It won't update until you check again.")
                .font(TicketFont.printed(size: 13, relativeTo: .footnote))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if savedShows.status(of: concert.id) == .going {
            let paid = savedShows.paidPrice(of: concert.id)
            if let paid {
                ReceiptRow(label: "You paid", value: paid.priceText())
            }
            Button(paid == nil ? "Add What You Paid" : "Change What You Paid", systemImage: "pencil") {
                askForPaidPrice()
            }
            .font(TicketFont.printed(size: 15, relativeTo: .subheadline, bold: true))
        }
        if let ticketURL = concert.ticketURL {
            Link(destination: ticketURL) {
                Label("Get Tickets on Ticketmaster", systemImage: "ticket")
                    .font(TicketFont.printed(size: 17, relativeTo: .headline, bold: true))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .inkProminentButton()
            .opensLinksInApp()
        }
        TearLine()
        VStack(alignment: .leading, spacing: 8) {
            Text("COMPARE PRICES ON")
                .font(TicketFont.printed(size: 12, relativeTo: .caption, bold: true))
                .tracking(1.5)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                // Each opens the price checker, so a cheaper price on another site replaces
                // the one on the ticket.
                ForEach(TicketSite.allCases) { site in
                    Button {
                        checkPrice(PriceCheckRequest(concerts: [concert], site: site))
                    } label: {
                        PriceTagLabel(text: site.rawValue)
                    }
                    .buttonStyle(TicketPressStyle())
                    .accessibilityHint("Reads this show's lowest price on \(site.rawValue)")
                }
            }
        }
    }

    @ViewBuilder
    private var venue: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(concert.venueName ?? "Venue not listed")
                .font(TicketFont.printed(size: 17, relativeTo: .headline, bold: true))
            if let address = concert.venueAddress {
                Text(address)
                    .foregroundStyle(.secondary)
            }
        }
        if let coordinate = venueCoordinate {
            Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500))) {
                Marker(concert.venueName ?? "Venue", coordinate: coordinate)
            }
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel("Map showing \(concert.venueName ?? "the venue")")

            Button(action: openDirections) {
                InkOutlineLabel(title: "Directions in Apple Maps", systemImage: "arrow.triangle.turn.up.right.diamond")
            }
            .buttonStyle(TicketPressStyle())
        }
        if let parkingInfo = concert.parkingInfo {
            TearLine()
            DisclosureGroup {
                Text(parkingInfo)
                    .font(TicketFont.printed(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            } label: {
                Label("Parking", systemImage: "car")
            }
        }
    }

    @ViewBuilder
    private var likedSongs: some View {
        let isShortened = !showsAllLikedSongs && songsYouLiked.count > Self.likedSongsPreviewCount
        let shown = isShortened ? Array(songsYouLiked.prefix(Self.likedSongsPreviewCount)) : songsYouLiked
        ForEach(Array(shown.enumerated()), id: \.element) { index, song in
            if index > 0 { DashedLine() }
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                    if let mainArtist = song.featuredOnSongBy {
                        Text("with \(mainArtist)")
                            .font(TicketFont.printed(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "heart.fill")
            }
            .labelStyle(LikedSongLabelStyle())
        }
        if isShortened {
            TearLine()
            Button("Show All \(songsYouLiked.count) Songs") {
                withAnimation { showsAllLikedSongs = true }
            }
            .font(TicketFont.printed(size: 15, relativeTo: .body, bold: true))
        }
    }

    /// The artist's latest setlist, printed like a show's program.
    @ViewBuilder
    private var setlist: some View {
        switch setlistState {
        case .loading:
            HStack {
                ProgressView()
                Text("Finding \(headliner)'s latest setlist…")
                    .foregroundStyle(.secondary)
            }
        case .none:
            Text("No recent setlists for \(headliner) on setlist.fm yet.")
                .foregroundStyle(.secondary)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .foregroundStyle(.secondary)
                Button("Try Again") { Task { await loadSetlist() } }
                    .font(TicketFont.printed(size: 15, relativeTo: .body, bold: true))
            }
        case .loaded(let setlist):
            VStack(alignment: .leading, spacing: 2) {
                if let date = setlist.date {
                    Text(date.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: TimeZone(identifier: "UTC")!)).uppercased())
                        .font(TicketFont.printed(size: 15, relativeTo: .subheadline, bold: true))
                        .tracking(1)
                }
                if let place = setlist.placeText {
                    Text(place).font(TicketFont.printed(size: 13)).foregroundStyle(.secondary)
                }
                if let tour = setlist.tourName {
                    Text(tour).font(TicketFont.printed(size: 13)).foregroundStyle(.secondary)
                }
            }
            TearLine()
            let likedTitles = profile[ArtistName.normalized(setlist.artistName)]?.likedSongTitles ?? []
            ForEach(Array(setlist.songs.enumerated()), id: \.offset) { index, song in
                if index > 0 { DashedLine() }
                let isLiked = likedTitles.contains(SongTitle.normalized(song))
                HStack(alignment: .firstTextBaseline) {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 28, alignment: .trailing)
                    Text(song)
                    Spacer()
                    if isLiked {
                        Image(systemName: "heart.fill")
                            .accessibilityLabel("Liked on Spotify")
                    }
                }
            }
        }
    }

    private var venueCoordinate: CLLocationCoordinate2D? {
        guard let latitude = concert.venueLatitude, let longitude = concert.venueLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    private func openDirections() {
        guard let coordinate = venueCoordinate else { return }
        let mapItem = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        mapItem.name = concert.venueName
        // Apple Maps routes from wherever the user is, so this app needs no location permission.
        mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }

    private func loadSetlist() async {
        guard let apiKey = SetlistFMConfig.apiKey else {
            setlistState = .failed(SetlistFMError.missingAPIKey.localizedDescription)
            return
        }
        setlistState = .loading
        do {
            if let setlist = try await SetlistFMAPI(apiKey: apiKey).latestSetlist(forArtistNamed: headliner) {
                setlistState = .loaded(setlist)
            } else {
                setlistState = .none
            }
        } catch is CancellationError {
            // The user left the screen; nothing to show.
        } catch {
            setlistState = .failed(error.localizedDescription)
        }
    }
}
