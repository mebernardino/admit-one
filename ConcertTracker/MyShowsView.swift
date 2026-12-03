import SwiftUI

/// The shows the user marked Going or Interested.
struct MyShowsView: View {
    @Environment(SavedShowsStore.self) private var savedShows
    @Environment(CheckedPricesStore.self) private var checkedPrices
    @State private var showToRemove: SavedShow?
    @Environment(\.openConcert) private var openConcert
    @Environment(\.checkPrice) private var checkPrice
    @Environment(\.ticketTransition) private var ticketTransition
    @AppStorage(TicketSite.preferredKey) private var priceSite = TicketSite.seatGeek
    @State private var collapsedSections = CollapsedSections(key: "collapsedMyShowsSections")

    var body: some View {
        let going = savedShows.upcoming(.going)
        let interested = savedShows.upcoming(.interested)
        let past = savedShows.past()

        Group {
            if savedShows.shows.isEmpty {
                ContentUnavailableView(
                    "No Saved Shows Yet",
                    systemImage: "bookmark",
                    description: Text("Open a show and tap Going or Interested to keep track of it here.")
                )
            } else {
                List {
                    // Interested first: those are the shows still being decided on.
                    savedSection("Interested", shows: interested, emptyText: "Shows you're interested in will appear here.")
                    savedSection("Going", shows: going, emptyText: "Shows you're going to will appear here.", asTickets: true)
                    if !past.isEmpty {
                        savedSection("Past", shows: past, emptyText: nil)
                    }
                }
                // No side margins of its own, so headers and tickets line up with the
                // concert list's.
                .contentMargins(.horizontal, 0, for: .scrollContent)
            }
        }
        .appBackground()
        .ticketNavigationTitle("My Shows")
        .confirmationDialog(
            "Remove from My Shows?",
            isPresented: Binding(get: { showToRemove != nil }, set: { if !$0 { showToRemove = nil } }),
            titleVisibility: .visible,
            presenting: showToRemove
        ) { show in
            Button("Remove", role: .destructive) {
                savedShows.remove(show)
            }
        } message: { _ in
            Text(SavedShowsStore.removalWarning)
        }
    }

    /// `asTickets` draws each show as a ticket stub, for shows the user is going to.
    @ViewBuilder
    private func savedSection(_ title: String, shows: [SavedShow], emptyText: String?, asTickets: Bool = false) -> some View {
        let isCollapsed = collapsedSections.isCollapsed(title)
        Section {
            if !isCollapsed {
                sectionRows(shows: shows, emptyText: emptyText, asTickets: asTickets)
            }
        } header: {
            // The same distance from the screen's edge as the concert list's headers.
            HStack(alignment: .center) {
                CollapsibleSectionHeader(title: title, isCollapsed: isCollapsed, showCount: shows.count) {
                    withAnimation(.snappy) { collapsedSections.toggle(title) }
                }
                Spacer(minLength: 12)
                if title == "Interested", !shows.isEmpty {
                    checkInterestedPricesButton(for: shows)
                }
            }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        } footer: {
            if title == "Going", !shows.isEmpty, !isCollapsed {
                Text("Swipe left on a show to remove it.")
                    .font(TicketFont.printed(size: 13))
            }
        }
    }

    @ViewBuilder
    private func sectionRows(shows: [SavedShow], emptyText: String?, asTickets: Bool) -> some View {
        if shows.isEmpty, let emptyText {
            Text(emptyText)
                .font(TicketFont.printed(size: 15, relativeTo: .body))
                .foregroundStyle(.secondary)
        }
        ForEach(shows) { show in
            row(for: show, asTicket: asTickets)
                .swipeActions {
                    // Not role: .destructive, which would slide the row away before
                    // the user has confirmed.
                    Button("Remove", systemImage: "trash") {
                        showToRemove = show
                    }
                    .tint(.red)
                }
        }
    }

    /// Opens each upcoming show the user is interested in on the chosen site, one after another,
    /// the same way Check All Prices does on the concert list. Every one is included,
    /// priced or not, since prices change while the user decides.
    private func checkInterestedPricesButton(for shows: [SavedShow]) -> some View {
        Button {
            checkPrice(PriceCheckRequest(concerts: shows.map(\.concert), site: priceSite))
        } label: {
            // Small enough to sit beside the header, in the tickets' print.
            Label("Check Prices", systemImage: "tag")
                .font(TicketFont.printed(size: 14, relativeTo: .subheadline, bold: true))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .overlay { Capsule().strokeBorder(lineWidth: 1.5) }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(TicketPressStyle())
        .accessibilityLabel("Check prices on \(priceSite.rawValue) for shows you're interested in")
    }

    @ViewBuilder
    private func row(for show: SavedShow, asTicket: Bool) -> some View {
        // With any price the user saved from another ticket site, like the concert list.
        let concert = show.concert.applyingCheckedPrice(checkedPrices.prices[show.concert.id])
        if asTicket || concert.hasHappened() {
            // Going tickets are stamped ADMITTED. After the show, every ticket is grayed
            // out as used: Going ones keep their ADMITTED stamp, Interested ones their label.
            Button {
                openConcert(ConcertSelection(concert: concert, reason: show.reason))
            } label: {
                TicketStub(concert: concert, reason: show.reason, status: show.status, isUsed: concert.hasHappened())
            }
            .buttonStyle(TicketPressStyle())
            .ticketTransitionSource(for: concert.id, in: ticketTransition)
            .ticketListRow()
        } else {
            ConcertRow(concert: concert, reason: show.reason)
        }
    }
}
