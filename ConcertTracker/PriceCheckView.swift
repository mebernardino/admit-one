import SwiftUI
import WebKit

/// Shows to read prices for on a ticket site, one after another: usually just the
/// show the user tapped, or every unpriced show for Check All Prices.
struct PriceCheckRequest: Identifiable {
    let concerts: [Concert]
    let site: TicketSite

    var id: String { concerts.map(\.id).joined(separator: ",") + site.rawValue }
}

/// Opens a ticket site to read a show's price. The concert list shows the page, so it
/// stays open even if saving the price hides that show's ticket.
struct CheckPriceAction {
    private let open: (PriceCheckRequest) -> Void

    init(_ open: @escaping (PriceCheckRequest) -> Void) {
        self.open = open
    }

    func callAsFunction(_ request: PriceCheckRequest) {
        open(request)
    }
}

extension EnvironmentValues {
    @Entry var checkPrice = CheckPriceAction { _ in }
}

/// A ticket site opened for one show at a time. Once the user is on that show's page, a
/// bar at the bottom shows the lowest price on it and saves it to the show's ticket: right
/// away, or with a Save button if the user turned automatic saving off. With several
/// shows, the bar also counts them off and moves on to the next one.
struct PriceCheckView: View {
    let request: PriceCheckRequest

    @Environment(CheckedPricesStore.self) private var checkedPrices
    @Environment(PreferencesStore.self) private var preferencesStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(CheckedPricesStore.savesAutomaticallyKey) private var savesAutomatically = true
    @State private var pageURL: URL?
    @State private var lowestPrice: Double?
    /// Which of the request's shows is open.
    @State private var position = 0

    private var concert: Concert { request.concerts[position] }
    private var site: TicketSite { request.site }
    private var isLastShow: Bool { position == request.concerts.count - 1 }

    var body: some View {
        NavigationStack {
            PriceReadingWebView(
                searches: site.searchURLs(for: concert),
                concert: concert,
                pageURL: $pageURL,
                lowestPrice: $lowestPrice
            )
                // A new page for each show, starting from its search.
                .id(concert.id)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(site.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { priceBar }
        }
        .onChange(of: lowestPrice) { saveAutomatically() }
        .sensoryFeedback(.success, trigger: savedPrice)
    }

    /// The price saved to this show's ticket, if any.
    private var savedPrice: Double? {
        checkedPrices.prices[concert.id]?.amount
    }

    /// A cheaper price for this show saved from another site, which this page's price
    /// doesn't replace.
    private var cheaperElsewhere: CheckedPrice? {
        guard let lowestPrice, let saved = checkedPrices.prices[concert.id],
              !CheckedPricesStore.shouldReplace(saved, with: lowestPrice, from: site),
              saved.site != site.rawValue else { return nil }
        return saved
    }

    /// Saves each lower price as more listings load, and leaves the page open so the
    /// user can keep looking.
    private func saveAutomatically() {
        if page == .thisShow, lowestPrice != nil {
            checkedPrices.recordCheck(concertID: concert.id, on: site)
        }
        guard savesAutomatically, page == .thisShow, let lowestPrice,
              CheckedPricesStore.shouldReplace(checkedPrices.prices[concert.id], with: lowestPrice, from: site) else { return }
        save(lowestPrice)
    }

    private func save(_ price: Double) {
        checkedPrices.save(CheckedPrice(amount: price, site: site.rawValue, checkedOn: .now), forConcertID: concert.id)
    }

    /// Opens the next show's search, or closes the page after the last one.
    private func moveOn() {
        guard !isLastShow else {
            dismiss()
            return
        }
        pageURL = nil
        lowestPrice = nil
        position += 1
    }

    private var priceBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if request.concerts.count > 1 { progressRow }
            priceRow
        }
        .padding()
        // Solid down to the screen's bottom edge, so the page doesn't show through under it.
        .background { Color.appBackground.ignoresSafeArea(edges: .bottom) }
    }

    /// Like "2 of 14 · Tyla", with the button to the next show.
    private var progressRow: some View {
        HStack {
            Text("\(position + 1) of \(request.concerts.count) · \(concert.performerNames.first ?? concert.name)")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(isLastShow ? "Finish" : savedPrice == nil ? "Skip" : "Next", action: moveOn)
                .buttonStyle(.bordered)
        }
    }

    private var priceRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(TicketFont.printed(size: 15, relativeTo: .body, bold: true))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let lowestPrice, page == .thisShow, cheaperElsewhere == nil {
                if savesAutomatically {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .accessibilityHidden(true)
                } else {
                    // Saving moves on: to the next show, or back to the list to see the price.
                    Button("Save to Ticket") {
                        save(lowestPrice)
                        moveOn()
                    }
                    .inkProminentButton()
                }
            }
        }
    }

    private var page: PriceReader.Page {
        PriceReader.page(pageURL, for: concert)
    }

    /// Like "Nov 18 at United Center".
    private var showText: String {
        let day = ConcertGroup.dateRangeText(from: concert.localDate, to: concert.localDate)
        return concert.venueName.map { "\(day) at \($0)" } ?? day
    }

    private var headline: String {
        switch page {
        case .notAShow: return "Open this show's page"
        case .otherShow: return "This is a different show"
        case .thisShow:
            guard let lowestPrice else { return "Looking for prices…" }
            if let other = cheaperElsewhere {
                // Found by the second break-it run: an equal price was called "cheaper".
                return other.amount == lowestPrice
                    ? "Same as \(other.site): \(dollars(other.amount))"
                    : "\(other.site) is cheaper: \(dollars(other.amount))"
            }
            return savesAutomatically ? "Saved \(dollars(lowestPrice)) to your ticket" : "Lowest: \(dollars(lowestPrice))"
        }
    }

    private var detail: String {
        switch page {
        case .notAShow: return "Tap the \(showText) show to read its prices."
        case .otherShow: return "Go back and tap the \(showText) show."
        case .thisShow: break
        }
        guard let lowestPrice else { return "Prices appear once the listings load." }
        if let other = cheaperElsewhere {
            return other.amount == lowestPrice
                ? "Your ticket keeps the \(other.site) price."
                : "Lowest here is \(dollars(lowestPrice)), so your ticket keeps the cheaper price."
        }
        if let maxPrice = preferencesStore.preferences.maxPrice, lowestPrice > Double(maxPrice) {
            return savesAutomatically
                ? "Over your \(dollars(Double(maxPrice))) budget, so this show is now hidden."
                : "Over your \(dollars(Double(maxPrice))) budget, so saving it hides this show."
        }
        return savesAutomatically ? "The cheapest ticket here. A lower one updates it." : "Cheapest ticket on this page."
    }

    private func dollars(_ amount: Double) -> String {
        amount.priceText()
    }
}

/// A web view that keeps reading the lowest price on the page, since ticket sites load
/// their listings a moment after the page itself.
private struct PriceReadingWebView: UIViewRepresentable {
    /// Tried in turn, moving on when one finds nothing or jumps to some other show.
    let searches: [URL]
    let concert: Concert
    @Binding var pageURL: URL?
    @Binding var lowestPrice: Double?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.allowsBackForwardNavigationGestures = true
        webView.uiDelegate = context.coordinator
        context.coordinator.startReading(webView)
        webView.load(URLRequest(url: searches.first ?? URL(string: "https://seatgeek.com")!))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stopReading()
    }

    final class Coordinator: NSObject, WKUIDelegate {
        var parent: PriceReadingWebView
        private var readingTask: Task<Void, Never>?
        /// Which of the searches is open.
        private var searchIndex = 0
        /// The show's own page is opened from an artist's list of dates only once, so going
        /// back to the list doesn't jump straight forward again.
        private var hasOpenedShowLink = false

        init(parent: PriceReadingWebView) {
            self.parent = parent
        }

        /// StubHub opens a show in a new tab, which a web view in an app ignores, so the
        /// tap did nothing. Such links open in place instead.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        func startReading(_ webView: WKWebView) {
            readingTask = Task { [weak webView] in
                while !Task.isCancelled, let webView {
                    await read(webView)
                    try? await Task.sleep(for: .seconds(1.5))
                }
            }
        }

        func stopReading() {
            readingTask?.cancel()
        }

        private func searchMissed(_ url: URL?, in webView: WKWebView) async -> Bool {
            if PriceReader.isSearchRedirect(url), PriceReader.page(url, for: parent.concert) == .otherShow { return true }
            return (try? await webView.evaluateJavaScript(PriceReader.noResultsScript) as? Bool) == true
        }

        private func read(_ webView: WKWebView) async {
            let url = webView.url
            // The search jumped to another show, or found nothing: try the next one, so the
            // user lands on this show's artist rather than someone else's or an empty page.
            if searchIndex + 1 < parent.searches.count, await searchMissed(url, in: webView) {
                searchIndex += 1
                webView.load(URLRequest(url: parent.searches[searchIndex]))
                return
            }
            if parent.pageURL != url {
                parent.pageURL = url
                parent.lowestPrice = nil
            }
            // On a search or an artist's page that lists this show, open the show itself
            // rather than asking the user to find it.
            if !hasOpenedShowLink, !PriceReader.isShowPage(url),
               let links = try? await webView.evaluateJavaScript(PriceReader.linksScript) as? [String],
               let showLink = PriceReader.showLink(in: links, for: parent.concert) {
                hasOpenedShowLink = true
                webView.load(URLRequest(url: showLink))
                return
            }
            guard PriceReader.isShowPage(url),
                  let texts = try? await webView.evaluateJavaScript(PriceReader.pageScript(for: url)) as? [String] else { return }
            // Prices can load in after a moment, so a price found once stays until the page
            // changes, and only a lower one replaces it while the page is open.
            if let price = PriceReader.lowestPrice(in: texts), price < parent.lowestPrice ?? .infinity {
                parent.lowestPrice = price
            }
        }
    }
}
