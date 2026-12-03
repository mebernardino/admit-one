import SwiftUI

/// The main screen: upcoming concerts near the user by artists they listen to.
struct EventsView: View {
    private enum LoadState {
        case loading(LoadingStage)
        case loaded(ConcertResults)
        case failed(String)
    }

    /// Pages opened from the toolbar. Every page, shows included, goes through one
    /// navigation path: mixing on/off destinations with pushed values made a show
    /// opened from My Shows close again right away.
    private enum Page: Hashable {
        case topArtists
        case myShows
    }

    @Environment(SpotifySession.self) private var spotifySession
    @Environment(PreferencesStore.self) private var preferencesStore
    @Environment(CheckedPricesStore.self) private var checkedPrices
    @Environment(SavedShowsStore.self) private var savedShowsStore
    private let notificationTaps = NotificationTaps.shared
    @AppStorage(CheckedPricesStore.savesAutomaticallyKey) private var savesPricesAutomatically = true
    @AppStorage(TicketSite.preferredKey) private var priceSite = TicketSite.seatGeek
    @State private var loadState = LoadState.loading(.gettingReady)
    @State private var isShowingFilters = false
    /// The ticket site open to read a show's price from.
    @State private var priceCheck: PriceCheckRequest?
    /// The show whose price was last checked, to tell the user if saving it hid the show.
    @State private var lastPriceCheck: PriceCheckRequest?
    /// Says a show was hidden because its saved price is over budget.
    @State private var hiddenShowNotice: HiddenShowNotice?
    @State private var navigationPath = NavigationPath()
    @State private var filterBarHeight: CGFloat = 0
    @State private var isRefreshing = false
    @State private var searches = SearchTracker()
    @State private var collapsedSections = CollapsedSections(key: "collapsedListSections")
    /// The first-launch tips have been shown, finished or skipped.
    @AppStorage("hasSeenTutorial") private var hasSeenTutorial = false
    /// Where each control the tips point at is on screen.
    @State private var tutorialTargets = TutorialTargets()
    /// Goes up each time the user asks to see the tutorial again, to scroll the list back to
    /// the top so the tips' controls are on screen.
    @State private var tutorialReplays = 0
    /// The app's own drop-down menus; only one is open at a time.
    @State private var menus = AppMenuState()
    /// Shows' pages zoom out of the ticket that was tapped.
    @Namespace private var ticketTransition
    /// Why the last refresh failed, shown over the list it kept.
    @State private var refreshError: String?
    /// The calendar is an alternate view of the same shows; the list stays the default.
    @State private var isShowingCalendar = false
    /// How far the concert list has scrolled up, capped at the filter bar's height.
    @State private var filterBarScrolledAway: CGFloat = 0
    /// While scrolling down the list, the sort and section buttons hide so the shows and
    /// the pinned section header get the room; the title bar stays. Scrolling up,
    /// reaching the top, or the button on the section header brings them back.
    @State private var areBarsHidden = false
    /// Bookkeeping for hiding the bars, which changes with every frame of scrolling but is
    /// never drawn. A plain object rather than screen state, so updating it doesn't redraw
    /// the list.
    private final class ScrollTracking {
        /// Where the list was when it last changed scrolling direction, to measure how far
        /// it has gone since.
        var turnPoint: CGFloat = 0
        /// When the bars last hid or came back. Their moving changes the list's size, which
        /// looks like scrolling, so that is ignored for a moment to avoid flickering.
        var barsChangedAt = Date.distantPast
    }
    @State private var scrollTracking = ScrollTracking()
    @State private var isUserScrolling = false
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(ConcertSort.storageKey) private var sort = ConcertSort.bestMatch
    /// Empty space after each section, so sections read as separate.
    private let sectionGap: CGFloat = 32
    /// The list and the calendar cross-fade. Not scaled: shrinking the whole screen showed
    /// a black strip around its edges while they swapped.
    private static let listCalendarSwap = AnyTransition.opacity
    /// The very top of the concert list, above the first section.
    private static let listTopID = "listTop"

    var body: some View {
        NavigationStack(path: $navigationPath) {
            content
                .appBackground()
                .navigationTitle("Admit One")
                // The ticket-style title in the toolbar replaces the system one; the
                // navigation title stays for VoiceOver and the back button.
                .toolbar(removing: .title)
                // A large title went blank once the list replaced the loading spinner,
                // and the filter and jump bars already use the space under the top bar.
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .top, spacing: 0) {
                    // The concert list floats the filters over its top instead.
                    if !isShowingConcertList { filterSummary }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        // In a stack so the tutorial can measure its size: a lone toolbar button
                        // becomes a system bar button that doesn't report anything.
                        HStack {
                            Button("My Shows", systemImage: "bookmark") { navigationPath.append(Page.myShows) }
                                .labelStyle(.iconOnly)
                        }
                        .padding(.horizontal, 6)
                        .tutorialTarget(.myShows, in: tutorialTargets)
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        TicketTitle(text: "Admit One")
                    }
                    .sharedBackgroundVisibility(.hidden)
                    // One item rather than three, so the buttons sit closer than the
                    // system's spacing between separate items.
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 0) {
                            if case .loaded = loadState {
                                checkAllPricesButton.tutorialTarget(.checkPrices, in: tutorialTargets)
                            }
                            if hasConcerts { calendarButton.tutorialTarget(.calendar, in: tutorialTargets) }
                            moreMenu.tutorialTarget(.more, in: tutorialTargets)
                        }
                        .labelStyle(.iconOnly)
                        .padding(.horizontal, 6)
                    }
                }
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .topArtists: TopArtistsView()
                    // These slide in as usual: zooming out of the bookmark left it stretched
                    // wide in the top bar afterward.
                    case .myShows: MyShowsView()
                    }
                }
                .navigationDestination(for: ConcertSelection.self) { selection in
                    ConcertDetailView(selection: selection, profile: listeningProfile)
                        .navigationTransition(.zoom(sourceID: selection.concert.id, in: ticketTransition))
                }
                .sheet(isPresented: $isShowingFilters) {
                    NavigationStack {
                        SearchSettingsView(preferences: preferencesStore.preferences, isInitialSetup: false) {
                            preferencesStore.save($0)
                        }
                    }
                }
        }
        .environment(\.openConcert, OpenConcertAction { navigationPath.append($0) })
        .environment(\.ticketTransition, ticketTransition)
        .environment(\.checkPrice, CheckPriceAction { request in
            priceCheck = request
            lastPriceCheck = request
        })
        // Here rather than on the ticket: saving a price can hide the ticket or turn a stack
        // into one ticket, and a page shown from the ticket would close with it.
        .sheet(item: $priceCheck, onDismiss: noticeIfShowWasHidden) { request in
            PriceCheckView(request: request)
        }
        .overlay(alignment: .top) {
            if let notice = hiddenShowNotice {
                HiddenShowBanner(notice: notice) {
                    checkedPrices.keepShowing(concertID: notice.concertID, atMaxPrice: notice.maxPrice)
                    withAnimation { hiddenShowNotice = nil }
                }
                .padding(.horizontal, 12)
                .padding(.top, 56)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(notice.concertID)
                // Fades on its own; the show stays hidden.
                .task {
                    try? await Task.sleep(for: .seconds(6))
                    withAnimation { hiddenShowNotice = nil }
                }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: hiddenShowNotice)
        .overlay {
            AppMenuOverlay(
                state: menus,
                moreMenu: moreMenuPanel,
                sortMenu: SortMenuPanel(sort: $sort) { menus.close() }
            )
        }
        // Tips about the main screen, the first time there are concerts to point at.
        .overlay {
            if !hasSeenTutorial, isShowingConcertList, navigationPath.isEmpty {
                TutorialOverlay(tutorialTargets: tutorialTargets) {
                    withAnimation { hasSeenTutorial = true }
                }
                .transition(.opacity)
            }
        }
        // A tapped price-check reminder goes straight to checking that show's price.
        .onChange(of: notificationTaps.priceCheckToOpen, initial: true) { _, concertID in
            guard let concertID else { return }
            notificationTaps.priceCheckToOpen = nil
            guard let show = savedShowsStore.shows.first(where: { $0.id == concertID }) else { return }
            let request = PriceCheckRequest(concerts: [show.concert], site: priceSite)
            priceCheck = request
            lastPriceCheck = request
        }
        // Reloads automatically whenever the filters change.
        .task(id: preferencesStore.preferences) { await loadConcerts() }
        .alert("Couldn't Refresh", isPresented: Binding(
            get: { refreshError != nil },
            set: { if !$0 { refreshError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(refreshError ?? "") Your list is from the last time it loaded.")
        }
    }

    private func noticeIfShowWasHidden() {
        guard let request = lastPriceCheck else { return }
        lastPriceCheck = nil
        guard let maxPrice = preferencesStore.preferences.maxPrice else { return }
        let hidden = request.concerts.filter { checkedPrices.hides(concertID: $0.id, maxPrice: maxPrice) }
        guard let first = hidden.first, let price = checkedPrices.prices[first.id] else { return }
        hiddenShowNotice = HiddenShowNotice(
            concertID: first.id,
            artist: first.performerNames.first ?? first.name,
            price: price.amount,
            maxPrice: maxPrice,
            hiddenCount: hidden.count
        )
    }

    /// The shows with prices the user saved from other ticket sites filled in, and without
    /// shows that still have no price if the user turned those off.
    private func withCheckedPrices(_ results: ConcertResults, includeUnpriced: Bool? = nil) -> ConcertResults {
        let preferences = preferencesStore.preferences
        return results.applyingCheckedPrices(
            checkedPrices.prices,
            maxPrice: preferences.maxPrice,
            kept: checkedPrices.kept(atMaxPrice: preferences.maxPrice),
            includeUnpriced: includeUnpriced ?? preferences.includeUnlistedPrices
        )
    }

    private var filterSummary: some View {
        FilterSummaryBar(preferences: preferencesStore.preferences) { isShowingFilters = true }
    }

    private var checkAllPricesButton: some View {
        let unpriced = unpricedConcerts
        return Button {
            let request = PriceCheckRequest(concerts: unpriced, site: priceSite)
            priceCheck = request
            lastPriceCheck = request
        } label: {
            // How many tickets are still unpriced, beside the tag.
            HStack(spacing: 4) {
                Image(systemName: "tag")
                if !unpriced.isEmpty {
                    Text("\(unpriced.count)")
                        .monospacedDigit()
                }
            }
        }
        .accessibilityLabel("Check All Prices")
        .accessibilityValue("\(unpriced.count) tickets to check on \(priceSite.rawValue)")
        .disabled(unpriced.isEmpty)
    }

    private var calendarButton: some View {
        Button(
            isShowingCalendar ? "Show List" : "Show Calendar",
            systemImage: isShowingCalendar ? "list.bullet" : "calendar"
        ) {
            withAnimation(.smooth(duration: 0.3)) { isShowingCalendar.toggle() }
        }
    }

    /// Opens the More menu below the button.
    private var moreMenu: some View {
        Button {
            menus.toggle(.more)
        } label: {
            Label {
                Text("More")
            } icon: {
                AppMenuButtonIcon(state: menus, menu: .more, systemImage: "ellipsis.circle", openSystemImage: "xmark.circle")
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { menus.moreButtonFrame = $0 }
    }

    private var moreMenuPanel: some View {
        MoreMenuPanel(
            savesPricesAutomatically: $savesPricesAutomatically,
            appearance: $appearance,
            priceSite: $priceSite,
            showTopArtists: {
                menus.close(animated: false)
                navigationPath.append(Page.topArtists)
            },
            showTutorial: {
                menus.close()
                // The tips point at the concert list, so leave the calendar for it.
                isShowingCalendar = false
                tutorialReplays += 1
                hasSeenTutorial = false
            },
            logOut: {
                menus.close(animated: false)
                spotifySession.signOut()
            }
        )
    }

    /// Every ticket without a price, in list order, for Check All Prices. Includes shows
    /// the list hides for having no price, since checking is how they get one.
    private var unpricedConcerts: [Concert] {
        guard case .loaded(let results) = loadState else { return [] }
        return ConcertListSection.unpricedConcerts(
            in: ConcertListSection.sections(for: withCheckedPrices(results, includeUnpriced: true), sortedBy: sort),
            recheckingFor: priceSite,
            alreadyChecked: { checkedPrices.wasCheckedSinceItsPrice(concertID: $0, on: priceSite) }
        )
    }

    private var hasConcerts: Bool {
        if case .loaded(let results) = loadState { return !withCheckedPrices(results).isEmpty }
        return false
    }

    private var isShowingConcertList: Bool {
        hasConcerts && !isShowingCalendar
    }

    /// What the user listens to, from the latest search (for marking liked songs).
    private var listeningProfile: ListeningProfile {
        if case .loaded(let results) = loadState { return results.profile }
        return [:]
    }

    @ViewBuilder
    private var content: some View {
        switch loadState {
        case .loading(let stage):
            LoadingStageView(stage: stage)
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Load Concerts", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await loadConcerts() } }
                    .inkProminentButton()
                Button("Change Filters") { isShowingFilters = true }
            }
        case .loaded(let results) where withCheckedPrices(results).isEmpty:
            ContentUnavailableView {
                Label("No Shows Found", systemImage: "music.note.house")
            } description: {
                Text("No shows by artists you listen to, or in your favorite genres, match your filters. Try more states, a bigger budget, or a longer date range.")
            } actions: {
                Button("Change Filters") { isShowingFilters = true }
                    .inkProminentButton()
            }
        case .loaded(let results) where isShowingCalendar:
            ConcertCalendarView(results: withCheckedPrices(results)) { await loadConcerts() }
                .transition(Self.listCalendarSwap)
        case .loaded(let results):
            let sections = ConcertListSection.sections(for: withCheckedPrices(results), sortedBy: sort)
            let hiddenOverBudget = results.hiddenByCheckedPrices(
                checkedPrices.prices, maxPrice: preferencesStore.preferences.maxPrice,
                kept: checkedPrices.kept(atMaxPrice: preferencesStore.preferences.maxPrice)
            )
            ScrollViewReader { scroller in
                // A scroll view rather than a List: a List snaps the shows below a ticket
                // stack into place after it opens or closes, instead of moving them along with it.
                ScrollView {
                    // Room for the filters, which float over the top of the list.
                    Color.clear.frame(height: filterBarHeight)
                        .id(Self.listTopID)
                    LazyVStack(spacing: 16, pinnedViews: .sectionHeaders) {
                        // Sections only appear when they have shows.
                        ForEach(sections) { section in
                            let isCollapsed = collapsedSections.isCollapsed(section.id)
                            let isFirstSection = section.id == sections.first?.id
                            Section {
                                if !isCollapsed {
                                    ForEach(section.groups) { group in
                                        ConcertGroupRow(group: group)
                                            .padding(.horizontal, 6)
                                            .tutorialTarget(
                                                isFirstSection && group.id == section.groups.first?.id ? .ticket : nil,
                                                in: tutorialTargets
                                            )
                                    }
                                }
                            } header: {
                                // The jump buttons scroll to the header, so the section's first show
                                // lands just below it. An id on the Section would go to its rows, and
                                // the pinned header would cover the first one.
                                CollapsibleSectionHeader(
                                    title: section.title,
                                    subtitle: section.subtitle,
                                    isCollapsed: isCollapsed,
                                    showCount: section.groups.reduce(0) { $0 + $1.concerts.count }
                                ) {
                                    withAnimation(.snappy) { collapsedSections.toggle(section.id) }
                                }
                                .tutorialTarget(isFirstSection ? .sectionHeader : nil, in: tutorialTargets)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    // On the title's line, so the subtitle keeps the full width.
                                    .overlay(alignment: .topTrailing) {
                                        if areBarsHidden {
                                            Button("Show Sort and Sections", systemImage: "chevron.down") {
                                                setBarsHidden(false)
                                            }
                                            .labelStyle(.iconOnly)
                                            .font(.subheadline.weight(.semibold))
                                            .buttonStyle(.bordered)
                                            .buttonBorderShape(.circle)
                                            .transition(.scale.combined(with: .opacity))
                                        }
                                    }
                                .padding(.horizontal)
                                .padding(.vertical, 6)
                                // Reaches up into the gap between sections, which is the same
                                // color, so no sliver of ticket shows above a pinned header
                                // while the jump bar slides away.
                                .background(Color.appBackground.padding(.top, -sectionGap))
                                .id(section.id)
                            } footer: {
                                Color.clear.frame(height: sectionGap)
                            }
                        }
                        // At the end, so shows hidden by a price you checked can still be brought back.
                        if !hiddenOverBudget.isEmpty, let maxPrice = preferencesStore.preferences.maxPrice {
                            HiddenOverBudgetList(concerts: hiddenOverBudget, maxPrice: maxPrice) { concert in
                                withAnimation { checkedPrices.keepShowing(concertID: concert.id, atMaxPrice: maxPrice) }
                            }
                            .padding(.horizontal, 6)
                        }
                    }
                    .padding(.bottom, 16)
                }
                .refreshable {
                    isRefreshing = true
                    // In its own task: SwiftUI cancels a refresh's own task when the screen
                    // redraws partway through, which would stop the search midway.
                    await Task { await loadConcerts() }.value
                    isRefreshing = false
                }
                // The filters float over the list's top edge: they slide away as the shows scroll
                // up but stay put during pull-to-refresh. The list reserves a fixed gap for them,
                // so hiding them never changes the list's size.
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    min(max(geometry.contentOffset.y + geometry.contentInsets.top, 0), filterBarHeight)
                } action: { _, scrolledAway in
                    filterBarScrolledAway = scrolledAway
                }
                .onScrollPhaseChange { _, phase in
                    isUserScrolling = phase == .interacting || phase == .decelerating
                }
                .onChange(of: tutorialReplays) {
                    scroller.scrollTo(Self.listTopID, anchor: .top)
                    setBarsHidden(false)
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { previous, position in
                    hideOrShowBars(scrolledFrom: previous, to: position)
                }
                .overlay(alignment: .top) {
                    let isHidden = filterBarHeight > 0 && filterBarScrolledAway >= filterBarHeight
                    VStack(spacing: 0) {
                        filterSummary
                            .tutorialTarget(.filters, in: tutorialTargets)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { filterBarHeight = $0 }
                            .offset(y: -filterBarScrolledAway)
                            .opacity(isHidden ? 0 : 1)
                            .allowsHitTesting(!isHidden)
                        // The system refresh spinner is hidden behind the filters, so show one below
                        // them; its background also covers the edge of the system one that peeks out.
                        if isRefreshing {
                            ProgressView()
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity)
                                .background(Color.appBackground)
                        }
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        if !areBarsHidden {
                            SectionJumpBar(
                                sections: sections,
                                sort: sort,
                                menus: menus
                            ) { sectionID in
                                // Jumping to a folded section opens it, so there's something to see.
                                withAnimation {
                                    collapsedSections.expand(sectionID)
                                    scroller.scrollTo(sectionID, anchor: .top)
                                }
                            }
                            .tutorialTarget(.jumpBar, in: tutorialTargets)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    // Keeps the jump bar from sliding over the navigation bar's title.
                    .clipped()
                    // One solid background behind the navigation bar and the jump bar, like
                    // the section headers', so the top of the screen reads as one surface.
                    .appBarBackground()
                }
                // The system blurs tickets under the navigation bar; the solid background
                // above replaces it.
                .scrollEdgeEffectHidden(true, for: .top)
            }
            .transition(Self.listCalendarSwap)
        }
    }

    /// How far to scroll in one direction before the bars hide or come back.
    private static let barToggleDistance: CGFloat = 40

    /// Hides the bars after scrolling down a bit, and brings them back after scrolling
    /// up a bit or near the top, like Safari's toolbar.
    private func hideOrShowBars(scrolledFrom previous: CGFloat, to position: CGFloat) {
        if position < filterBarHeight {
            if areBarsHidden { setBarsHidden(false) }
            scrollTracking.turnPoint = position
            return
        }
        // Moving the bars changes the list's size, which isn't the user scrolling.
        guard isUserScrolling, Date.now.timeIntervalSince(scrollTracking.barsChangedAt) > 0.5 else {
            scrollTracking.turnPoint = position
            return
        }
        let isScrollingDown = position > previous
        let wasScrollingDown = previous > scrollTracking.turnPoint
        if isScrollingDown != wasScrollingDown { scrollTracking.turnPoint = previous }
        let distance = position - scrollTracking.turnPoint
        if distance > Self.barToggleDistance, !areBarsHidden {
            setBarsHidden(true)
        } else if distance < -Self.barToggleDistance, areBarsHidden {
            setBarsHidden(false)
        }
    }

    private func setBarsHidden(_ hidden: Bool) {
        scrollTracking.barsChangedAt = .now
        withAnimation(.smooth(duration: 0.3)) { areBarsHidden = hidden }
    }

    private func loadConcerts() async {
        guard let apiKey = TicketmasterConfig.apiKey else {
            loadState = .failed(TicketmasterError.missingAPIKey.localizedDescription)
            return
        }
        let search = searches.start(with: preferencesStore.preferences)
        if !search.keepsListOnScreen {
            searches.clear()
            loadState = .loading(.gettingReady)
        }

        do {
            let finder = ConcertFinder(
                spotify: SpotifyAPI(session: spotifySession),
                ticketmaster: TicketmasterAPI(apiKey: apiKey)
            )
            let results = try await finder.findConcerts(preferences: search.preferences) { stage in
                // While refreshing, keep showing the current list instead of a spinner.
                guard searches.isCurrent(search), !search.keepsListOnScreen else { return }
                loadState = .loading(stage)
            }
            guard searches.isCurrent(search) else { return }
            searches.show(search)
            savedShowsStore.refresh(from: results)
            loadState = .loaded(results)
        } catch is CancellationError {
            // Filters changed mid-search; the new search takes over.
        } catch let error as URLError where error.code == .cancelled {
            // The same, caught partway through a download.
        } catch {
            guard searches.isCurrent(search) else { return }
            if search.keepsListOnScreen {
                // Keep the shows already on screen rather than swapping them for an error.
                refreshError = error.localizedDescription
            } else {
                loadState = .failed(error.localizedDescription)
            }
        }
    }
}

/// One titled section of the concert list.
struct ConcertListSection: Identifiable {
    let id: String
    /// Short label for the jump bar.
    let shortTitle: String
    let title: String
    let subtitle: String
    let groups: [ConcertGroup]

    /// The shows without a price, in the order they're listed, each once.
    /// The shows Check All Prices goes through, in list order: those with no price, and,
    /// with `site` given, those priced from any other site, so switching sites lets the
    /// user check them all again there. Ticketmaster's own prices are left alone.
    /// Shows already checked on `site` since their price was found elsewhere are left out,
    /// as `alreadyChecked` says.
    static func unpricedConcerts(
        in sections: [ConcertListSection],
        recheckingFor site: TicketSite? = nil,
        alreadyChecked: (String) -> Bool = { _ in false }
    ) -> [Concert] {
        var seenIDs = Set<String>()
        return sections
            .flatMap(\.groups)
            .flatMap(\.concerts)
            .filter { concert in
                let pricedElsewhere = site != nil && concert.priceSource != nil && concert.priceSource != site?.rawValue
                let needsCheck = concert.priceRange == nil || (pricedElsewhere && !alreadyChecked(concert.id))
                return needsCheck && seenIDs.insert(concert.id).inserted
            }
    }

    static func sections(for results: ConcertResults, sortedBy sort: ConcertSort) -> [ConcertListSection] {
        var sections: [ConcertListSection] = []
        if !results.recommended.isEmpty {
            // In Best Match order, say what the ranking is based on so the top shows make sense.
            let subtitle = sort == .bestMatch
                ? "Ranked by how much you listen to each artist on Spotify · top artists up to a year ahead"
                : "Artists you listen to · your top artists up to a year ahead"
            sections.append(ConcertListSection(
                id: "recommended", shortTitle: "For You", title: "Recommended For You",
                subtitle: subtitle, groups: sort.apply(to: results.recommended)
            ))
        }
        if !results.revisit.isEmpty {
            sections.append(ConcertListSection(
                id: "revisit", shortTitle: "Revisit", title: "Revisit Artists",
                subtitle: "Artists you haven't played in a while", groups: sort.apply(to: results.revisit)
            ))
        }
        for genreSection in results.genreSections {
            sections.append(ConcertListSection(
                id: "genre-\(genreSection.genre.id)", shortTitle: genreSection.genre.name,
                title: "Because you like \(genreSection.genre.name)",
                subtitle: "Other artists in this genre", groups: sort.apply(to: genreSection.groups)
            ))
        }
        return sections
    }
}

/// A sort menu, then buttons for jumping straight to each section of the list.
struct SectionJumpBar: View {
    let sections: [ConcertListSection]
    let sort: ConcertSort
    /// The sort menu is drawn by the main screen over everything; this opens and places it.
    let menus: AppMenuState
    let onSelect: (String) -> Void

    var body: some View {
        // The sort button scrolls along with the jump buttons, as the first in the row.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                sortButton
                // Jump buttons only help when there's more than one section.
                if sections.count > 1 {
                    ForEach(sections) { section in
                        Button {
                            onSelect(section.id)
                        } label: {
                            Text("\(section.shortTitle) (\(section.groups.count))")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityHint("Jumps to this section")
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        // Scrolling the row closes the sort menu, which would otherwise be left behind.
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { menus.close() }
        }
    }

    private var sortButton: some View {
        Button {
            menus.toggle(.sort)
        } label: {
            Label {
                Text(sort.label)
            } icon: {
                AppMenuButtonIcon(state: menus, menu: .sort, systemImage: "arrow.up.arrow.down")
            }
            .font(.subheadline.weight(.semibold))
        }
        .inkProminentButton()
        .buttonBorderShape(.capsule)
        .accessibilityLabel("Sort by \(sort.label)")
        .accessibilityHint("Shows the ways to sort shows")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { menus.sortButtonFrame = $0 }
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?
    /// Set for a section that folds shut: an arrow after the title points down while
    /// it's open and to the side while it's folded.
    var isCollapsed: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title.uppercased())
                    .font(TicketFont.headline(size: 28, relativeTo: .title2))
                    // A color rather than .primary, which a List header would turn gray.
                    .foregroundStyle(Color.primary)
                if let isCollapsed {
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .accessibilityHidden(true)
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(TicketFont.printed(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
        .padding(.vertical, 4)
    }
}

/// A section header the user taps to fold the section shut or open it again. An arrow
/// beside the title shows which, and a folded section says how many shows it hides.
struct CollapsibleSectionHeader: View {
    let title: String
    var subtitle: String?
    let isCollapsed: Bool
    let showCount: Int
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            SectionHeader(title: title, subtitle: isCollapsed ? hiddenText : subtitle, isCollapsed: isCollapsed)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
        .accessibilityHint(isCollapsed ? "Shows this section" : "Hides this section")
    }

    private var hiddenText: String {
        showCount == 1 ? "1 show hidden" : "\(showCount) shows hidden"
    }
}

/// An artist's shows: a single ticket, or a stack with a ticket per show. Tapping
/// the stack makes the tickets underneath pop out into full tickets.
struct ConcertGroupRow: View {
    @Environment(SavedShowsStore.self) private var savedShows
    @Environment(\.openConcert) private var openConcert
    @Environment(\.ticketTransition) private var ticketTransition
    let group: ConcertGroup
    @State private var isSpread = false

    /// How far each ticket under a closed stack peeks out, and how many show.
    private static let peek: CGFloat = 6
    private static let visibleUnderneath = 2

    var body: some View {
        if group.concerts.count == 1 {
            ConcertRow(concert: group.first, reason: group.reason)
        } else {
            // One row for the whole stack, so the tickets can slide out from under the
            // top one instead of the list fading separate rows in and out.
            VStack(spacing: isSpread ? 16 : 0) {
                // The same top ticket either way, so restacking doesn't bring in a new
                // ticket from above; only what's printed on it changes.
                Button {
                    if isSpread {
                        openConcert(ConcertSelection(concert: group.first, reason: group.reason))
                    } else {
                        toggle()
                    }
                } label: {
                    if isSpread {
                        TicketStub(concert: group.first, reason: group.reason, status: savedShows.status(of: group.first.id))
                    } else {
                        TicketStub(group: group)
                    }
                }
                .buttonStyle(TicketPressStyle())
                .ticketTransitionSource(for: group.first.id, in: ticketTransition)
                .accessibilityHint(isSpread ? "" : "Shows a ticket for each date")
                .zIndex(1)
                ForEach(Array(group.concerts.dropFirst().enumerated()), id: \.element.id) { index, concert in
                    ticketUnderneath(concert, depth: index + 1)
                }
                if isSpread {
                    Button(action: toggle) {
                        Label("Restack \(group.artistName)", systemImage: "rectangle.stack")
                            .font(TicketFont.printed(size: 13, bold: true))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderless)
                    .transition(.opacity)
                }
            }
        }
    }

    /// While stacked, only the bottom edge of each ticket underneath shows, a bit
    /// narrower the deeper it is. Spread out, it's a full ticket.
    private func ticketUnderneath(_ concert: Concert, depth: Int) -> some View {
        let isVisible = depth <= Self.visibleUnderneath
        return ConcertTicketButton(concert: concert, reason: group.reason)
            .frame(height: isSpread ? nil : (isVisible ? Self.peek : 0), alignment: .bottom)
            .clipped()
            .padding(.horizontal, isSpread ? 0 : 12 * CGFloat(depth))
            .brightness(isSpread ? 0 : -0.08 * Double(depth))
            .allowsHitTesting(isSpread)
            .accessibilityHidden(!isSpread)
            .zIndex(Double(-depth))
    }

    /// Spreading out pops the tickets with a little bounce; restacking slides them
    /// straight back up underneath, and the shows below move up along with them.
    private func toggle() {
        let animation: Animation = isSpread ? .smooth(duration: 0.35) : .spring(response: 0.5, dampingFraction: 0.68)
        withAnimation(animation) { isSpread.toggle() }
    }
}

/// Shows the active filters; tapping it opens them for editing.
struct FilterSummaryBar: View {
    let preferences: SearchPreferences
    let onTap: () -> Void

    private var summary: String {
        let price = preferences.maxPrice.map { "Under $\($0)" } ?? "Any price"
        let range = preferences.effectiveDateRange()
        let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: range.end)!
        let dates = "\(range.start.formatted(.dateTime.month(.abbreviated).day())) – \(lastDay.formatted(.dateTime.month(.abbreviated).day()))"
        return "\(preferences.areaSummary) · \(price) · \(dates)"
    }

    var body: some View {
        Button(action: onTap) {
            HStack {
                Image(systemName: "line.3.horizontal.decrease.circle")
                Text(summary)
                    .font(.subheadline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer()
                Text("Edit")
                    .font(.subheadline.bold())
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .appBarBackground()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens search filters")
    }
}

/// One show as a ticket in its own list row.
struct ConcertRow: View {
    let concert: Concert
    /// Why this show was recommended, if it was.
    var reason: String?

    var body: some View {
        ConcertTicketButton(concert: concert, reason: reason)
            .ticketListRow()
    }
}

/// One show as a ticket; tapping it opens the show's details.
struct ConcertTicketButton: View {
    @Environment(SavedShowsStore.self) private var savedShows
    @Environment(\.openConcert) private var openConcert
    @Environment(\.ticketTransition) private var ticketTransition
    let concert: Concert
    var reason: String?

    var body: some View {
        Button {
            openConcert(ConcertSelection(concert: concert, reason: reason))
        } label: {
            TicketStub(concert: concert, reason: reason, status: savedShows.status(of: concert.id))
        }
        .buttonStyle(TicketPressStyle())
        .ticketTransitionSource(for: concert.id, in: ticketTransition)
    }
}

struct PriceLine: View {
    let priceRange: PriceRange?
    let genre: String?
    /// The show to look up on other ticket sites when Ticketmaster lists no price.
    let concert: Concert
    /// The ticket's own status, which a stack doesn't have: its price covers every show in
    /// it, so going to the first one mustn't change the stack's price line.
    let status: ShowStatus?
    @Environment(\.checkPrice) private var checkPrice
    @Environment(PreferencesStore.self) private var preferencesStore
    @Environment(SavedShowsStore.self) private var savedShows

    private var isGoing: Bool { status == .going }

    private var shownPriceAge: String? { isGoing ? nil : concert.priceAge() }

    /// What the user paid for their ticket, which replaces the listed price once they have one.
    private var paidPrice: Double? { isGoing ? savedShows.paidPrice(of: concert.id) : nil }

    /// Not for shows they're going to: the budget is for deciding, and that's done.
    private var isOverBudget: Bool {
        guard !isGoing, let priceRange, let maxPrice = preferencesStore.preferences.maxPrice else { return false }
        return priceRange.min > Double(maxPrice)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let paidPrice {
                Text("Paid \(paidPrice.priceText())")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
            } else if let priceRange, isOverBudget {
                // Only shows the user kept on purpose get here over budget. The show's page
                // says where the price came from.
                Text(priceRange.displayText)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                Text("· over budget")
                    .foregroundStyle(.secondary)
            } else if let priceRange {
                Text(priceRange.fromText(site: concert.priceSource))
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                // A price from another site doesn't update itself, so say how old it is. Not on
                // Going tickets, where the ADMITTED stamp sits over that end of the line and
                // the price matters less; their page still says when it was checked.
                if let age = shownPriceAge {
                    Text("· \(age)")
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }
            } else {
                Menu {
                    Section("Search for this show on") {
                        ForEach(TicketSite.allCases) { site in
                            Button(site.rawValue) {
                                checkPrice(PriceCheckRequest(concerts: [concert], site: site))
                            }
                        }
                    }
                } label: {
                    Label("Check prices", systemImage: "tag")
                        .fontWeight(.semibold)
                }
                // Borderless keeps taps on the button from also opening the row's details.
                .buttonStyle(.borderless)
                .accessibilityHint("Price not listed on Ticketmaster. Searches other ticket sites.")
                .opensLinksInApp()
            }
            // Left off when the price's age is shown, so the line still fits beside the
            // ADMITTED stamp; the section header usually names the genre anyway.
            if let genre, !isOverBudget, shownPriceAge == nil, !isGoing {
                Text("· \(genre)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(TicketFont.printed(size: 13))
        .lineLimit(1)
    }
}

/// A show hidden because the price the user saved for it is over their budget.
struct HiddenShowNotice: Equatable {
    let concertID: String
    let artist: String
    let price: Double
    let maxPrice: Int
    /// More than one when checking several shows hid several; those are brought back
    /// from the Hidden Over Budget list instead.
    var hiddenCount = 1
}

/// Slides down after a saved price hides a show, with a button to keep it in the list.
private struct HiddenShowBanner: View {
    let notice: HiddenShowNotice
    let onKeepShowing: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "eye.slash")
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.hiddenCount == 1 ? "\(notice.artist) hidden" : "\(notice.hiddenCount) shows hidden")
                    .font(TicketFont.printed(size: 15, relativeTo: .body, bold: true))
                Text(notice.hiddenCount == 1
                     ? "\(dollars(notice.price)) is over your \(dollars(Double(notice.maxPrice))) budget"
                     : "Over your \(dollars(Double(notice.maxPrice))) budget. Bring them back from Hidden Over Budget at the end of the list.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if notice.hiddenCount == 1 {
                Button("Keep Showing", action: onKeepShowing)
                    .inkProminentButton()
                    .font(.footnote.weight(.semibold))
            }
        }
        .padding(14)
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }

    private func dollars(_ amount: Double) -> String {
        amount.priceText()
    }
}

/// Shows hidden because a price the user checked is over their budget, each with a
/// button to bring it back into the list.
private struct HiddenOverBudgetList: View {
    let concerts: [Concert]
    let maxPrice: Int
    let onKeepShowing: (Concert) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Hidden Over Budget",
                subtitle: "Prices you checked are over your \(maxPrice.formatted(.currency(code: "USD").precision(.fractionLength(0)))) budget"
            )
            .padding(.horizontal, 10)
            VStack(spacing: 0) {
                ForEach(concerts) { concert in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(concert.performerNames.first ?? concert.name)
                                .font(TicketFont.printed(size: 15, relativeTo: .body, bold: true))
                            Text([ConcertGroup.dateRangeText(from: concert.localDate, to: concert.localDate), concert.venueName]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            if let price = concert.priceRange {
                                Text("from \(price.displayText)\(concert.priceSource.map { " on \($0)" } ?? "")")
                                    .font(.footnote.weight(.semibold))
                            }
                        }
                        Spacer(minLength: 0)
                        Button("Keep Showing") { onKeepShowing(concert) }
                            .buttonStyle(.bordered)
                            .font(.footnote.weight(.semibold))
                    }
                    .padding(14)
                    if concert.id != concerts.last?.id {
                        Divider().padding(.leading, 14)
                    }
                }
            }
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: 16))
        }
        .padding(.top, 8)
    }
}
