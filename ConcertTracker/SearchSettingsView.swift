import SwiftUI

/// Where to look for concerts (a country, or US states), how much, and when. Shown once after
/// login, one question per card, and again as a single Filters form whenever the user taps the filter bar.
struct SearchSettingsView: View {
    /// The cards of first-time setup, in order.
    enum SetupStep: Int, CaseIterable {
        case place, budget, dates

        var prompt: String {
            switch self {
            case .place: "Pick the states you'd go to a show in, or search near a place."
            case .budget: "What's the most you'd pay for the cheapest ticket? $150 is already set, so you can just tap Next."
            case .dates: "When are you free? The next 3 months are already set."
            }
        }
    }

    private static let defaultMaxPrice = SearchPreferences.makeDefault().maxPrice ?? 150

    let isInitialSetup: Bool
    let onSave: (SearchPreferences) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: SearchPreferences
    @State private var maxPriceText: String
    @State private var radiusText: String
    @State private var placeQuery: String
    @State private var isFindingPlace = false
    @State private var placeError: String?
    @State private var setupStep = SetupStep.place

    init(preferences: SearchPreferences, isInitialSetup: Bool, onSave: @escaping (SearchPreferences) -> Void) {
        self.isInitialSetup = isInitialSetup
        self.onSave = onSave
        _draft = State(initialValue: preferences)
        _maxPriceText = State(initialValue: String(preferences.maxPrice ?? Self.defaultMaxPrice))
        _radiusText = State(initialValue: String(preferences.radiusMiles))
        _placeQuery = State(initialValue: preferences.place?.name ?? "")
    }

    private var canSave: Bool { draft.hasSearchArea && blankNumber == nil }

    /// What to type into a number box the user emptied, if any. An empty box would
    /// otherwise save the number it showed before, which the user can no longer see.
    private var blankNumber: String? {
        Self.blankNumberMessage(for: draft, maxPriceText: maxPriceText, radiusText: radiusText)
    }

    static func blankNumberMessage(for draft: SearchPreferences, maxPriceText: String, radiusText: String) -> String? {
        if draft.maxPrice != nil,
           SearchPreferences.wholeNumber(fromTypedText: maxPriceText, within: SearchPreferences.maxPriceLimit) == nil {
            return "Type a max price, or turn off Set a max price."
        }
        if draft.searchArea == .nearPlace,
           SearchPreferences.wholeNumber(fromTypedText: radiusText, within: SearchPreferences.radiusLimit) == nil {
            return "Type a distance in miles."
        }
        return nil
    }

    /// The US first (most users search there), then the rest by name.
    private var countriesByName: [String] {
        ["US"] + SearchPreferences.searchableCountryCodes.filter { $0 != "US" }.sorted {
            SearchPreferences.countryName($0).localizedCompare(SearchPreferences.countryName($1)) == .orderedAscending
        }
    }

    /// What still has to be chosen before the first search, if anything.
    private var missingChoice: String? {
        guard !canSave else { return nil }
        if let blankNumber { return blankNumber }
        return draft.searchArea == .nearPlace ? "Find a place above to continue." : "Choose at least one state to continue."
    }

    /// The same speckled paper every time the page opens.
    private static let paperSeed = PaperTexture.seed(forArtist: "Filters")

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if isInitialSetup {
                    panel {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: Double(setupStep.rawValue + 1), total: Double(SetupStep.allCases.count))
                            Text("STEP \(setupStep.rawValue + 1) OF \(SetupStep.allCases.count)")
                                .font(TicketFont.printed(size: 12, relativeTo: .caption, bold: true))
                                .tracking(1.5)
                            Text(setupStep.prompt)
                                .foregroundStyle(.secondary)
                        }
                    }
                    switch setupStep {
                    case .place: placeSections
                    case .budget: budgetSection
                    case .dates: datesSection
                    }
                } else {
                    placeSections
                    budgetSection
                    datesSection
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: maxPriceText) {
            guard let dollars = SearchPreferences.wholeNumber(fromTypedText: maxPriceText, within: SearchPreferences.maxPriceLimit) else { return }
            draft.maxPrice = dollars
            if maxPriceText != String(dollars) { maxPriceText = String(dollars) }
        }
        // The tickets' typewriter print for everything that doesn't set its own font.
        .font(TicketFont.printed(size: 16, relativeTo: .body))
        .appBackground()
        .ticketNavigationTitle(isInitialSetup ? "Find Concerts" : "Filters")
        .toolbar {
            if !isInitialSetup {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .font(TicketFont.printed(size: 16, relativeTo: .body))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", action: save)
                        .font(TicketFont.printed(size: 16, relativeTo: .body, bold: true))
                        .disabled(!canSave)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isInitialSetup {
                // A big, always-visible button so first-time users know how to continue.
                VStack(spacing: 6) {
                    if let missingChoice {
                        Text(missingChoice)
                            .font(TicketFont.printed(size: 15, relativeTo: .subheadline))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        if let previous = SetupStep(rawValue: setupStep.rawValue - 1) {
                            Button {
                                withAnimation { setupStep = previous }
                            } label: {
                                Text("Back")
                                    .font(TicketFont.printed(size: 17, relativeTo: .headline, bold: true))
                                    .frame(maxWidth: 110, minHeight: 50)
                            }
                            .buttonStyle(.bordered)
                        }
                        // iOS fades a turned-off prominent button until its text is hard to
                        // read, so a turned-off one is drawn as solid gray with readable text.
                        if canSave {
                            nextButton.inkProminentButton()
                        } else {
                            nextButton.buttonStyle(TurnedOffButtonStyle()).disabled(true)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                // Solid backing so the form doesn't show through, even when the button is disabled.
                .frame(maxWidth: .infinity)
                .appBarBackground()
            }
        }
        .onChange(of: draft.startDate) {
            if draft.endDate < draft.startDate { draft.endDate = draft.startDate }
        }
    }

    /// Buttons only, no swiping, so nobody can skip past choosing where to look.
    private var nextButton: some View {
        Button {
            if let next = SetupStep(rawValue: setupStep.rawValue + 1) {
                withAnimation { setupStep = next }
            } else {
                save()
            }
        } label: {
            Text(setupStep == SetupStep.allCases.last ? "Show Concerts" : "Next")
                .font(TicketFont.printed(size: 17, relativeTo: .headline, bold: true))
                .frame(maxWidth: .infinity, minHeight: 50)
        }
    }

    /// Content printed on a paper panel.
    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        PaperPanel(paperSeed: Self.paperSeed, content: content)
    }

    /// A titled part of the page: a header like the concert list's, a panel, and a note.
    private func section<Content: View, Note: View>(
        _ title: String,
        @ViewBuilder content: () -> Content,
        @ViewBuilder note: () -> Note
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
                .padding(.horizontal, 4)
            panel(content)
            note()
                .font(TicketFont.printed(size: 13))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private var placeSections: some View {
        whereSection
        if draft.searchArea == .nearPlace {
            distanceSection
        }
    }

    private var whereSection: some View {
        section(isInitialSetup ? "Where do you want to see shows?" : "Where") {
            HStack(spacing: 12) {
                StampToggle(title: "Country / State", isOn: draft.searchArea == .region, tilt: 0) {
                    draft.searchArea = .region
                }
                StampToggle(title: "Near a Place", isOn: draft.searchArea == .nearPlace, tilt: 0) {
                    draft.searchArea = .nearPlace
                }
            }
            TearLine()

            switch draft.searchArea {
            case .region:
                Menu {
                    Picker("Country", selection: $draft.countryCode) {
                        ForEach(countriesByName, id: \.self) { code in
                            Text(SearchPreferences.countryName(code)).tag(code)
                        }
                    }
                } label: {
                    PanelRow(label: "Country") {
                        Text(SearchPreferences.countryName(draft.countryCode))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
                if draft.searchesByState {
                    DashedLine()
                    NavigationLink {
                        StatePickerView(selectedCodes: $draft.stateCodes)
                    } label: {
                        PanelRow(label: "States") {
                            Text(draft.areaSummary)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            case .nearPlace:
                HStack(spacing: 12) {
                    TextField("ZIP, city, or address", text: $placeQuery)
                        .textContentType(.fullStreetAddress)
                        .submitLabel(.search)
                        .onSubmit(findPlace)
                        .fillInBlank()
                    if isFindingPlace {
                        ProgressView()
                    } else {
                        Button("Find", action: findPlace)
                            .font(TicketFont.printed(size: 16, relativeTo: .body, bold: true))
                            .disabled(placeQuery.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let place = draft.place {
                    Label(place.name, systemImage: "mappin.and.ellipse")
                        .font(TicketFont.printed(size: 15, relativeTo: .subheadline, bold: true))
                }
            }
        } note: {
            switch draft.searchArea {
            case .region where !draft.searchesByState:
                Text("Shows anywhere in \(draft.areaSummary) are included.")
            // First-time setup says this next to the Show Concerts button instead.
            case .region where draft.stateCodes.isEmpty && !isInitialSetup:
                Text("Choose at least one state to search.")
            case .nearPlace:
                if let placeError {
                    Text(placeError).foregroundStyle(.red)
                } else if draft.place == nil {
                    Text("Type a ZIP code, city, or address and tap Find.")
                }
            default:
                EmptyView()
            }
        }
    }

    private var distanceSection: some View {
        section("Distance") {
            PanelRow(label: "Within") {
                TextField("Miles", text: $radiusText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .fillInBlank()
                    .accessibilityLabel("Distance in miles")
                Text("miles")
            }
            if SearchPreferences.wholeNumber(fromTypedText: radiusText, within: SearchPreferences.radiusLimit) == nil {
                Text("Type a distance in miles.").foregroundStyle(.red)
            }
            Slider(value: radiusBinding, in: Double(SearchPreferences.radiusSliderRange.lowerBound)...Double(SearchPreferences.radiusSliderRange.upperBound), step: 5) {
                Text("Distance")
            } minimumValueLabel: {
                Text("\(SearchPreferences.radiusSliderRange.lowerBound)")
            } maximumValueLabel: {
                Text("\(SearchPreferences.radiusSliderRange.upperBound)")
            }
        } note: {
            Text("Drag the slider, or type any distance up to \(SearchPreferences.radiusLimit.upperBound) miles.")
        }
        .onChange(of: radiusText) {
            guard let miles = SearchPreferences.wholeNumber(fromTypedText: radiusText, within: SearchPreferences.radiusLimit) else { return }
            draft.radiusMiles = miles
            // Show the corrected number if the typed one was out of range.
            if radiusText != String(miles) { radiusText = String(miles) }
        }
    }

    private var radiusBinding: Binding<Double> {
        Binding {
            Double(min(draft.radiusMiles, SearchPreferences.radiusSliderRange.upperBound))
        } set: {
            draft.radiusMiles = Int($0)
            radiusText = String(Int($0))
        }
    }

    private var datesSection: some View {
        section("Dates") {
            PanelRow(label: "From") {
                DatePicker("From", selection: $draft.startDate, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                    .labelsHidden()
            }
            DashedLine()
            PanelRow(label: "To") {
                DatePicker("To", selection: $draft.endDate, in: draft.startDate..., displayedComponents: .date)
                    .labelsHidden()
            }
        } note: {
            EmptyView()
        }
    }

    private var budgetSection: some View {
        section("Budget") {
            Toggle("Set a max price", isOn: hasMaxPriceBinding)
            if draft.maxPrice != nil {
                DashedLine()
                PanelRow(label: "Cheapest ticket up to") {
                    Text("$")
                    TextField("Price", text: $maxPriceText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                        .fillInBlank()
                        .accessibilityLabel("Maximum price in dollars")
                }
                if !maxPriceIsTyped {
                    Text("Type a max price, or turn off Set a max price.").foregroundStyle(.red)
                }
                Slider(value: maxPriceBinding, in: Double(SearchPreferences.maxPriceSliderRange.lowerBound)...Double(SearchPreferences.maxPriceSliderRange.upperBound), step: 10) {
                    Text("Max price")
                } minimumValueLabel: {
                    Text("$\(SearchPreferences.maxPriceSliderRange.lowerBound)")
                } maximumValueLabel: {
                    Text("$\(SearchPreferences.maxPriceSliderRange.upperBound)")
                }
            }
            DashedLine()
            Toggle("Include shows with no listed price", isOn: $draft.includeUnlistedPrices)
        } note: {
            Text("Ticketmaster doesn't list prices for every show. Those are marked \"Price not listed.\"")
        }
        // Switches in the tickets' ink, clearly filled in when on.
        .toggleStyle(InkSwitchStyle())
    }

    /// False while the max-price box is turned on but empty.
    private var maxPriceIsTyped: Bool {
        draft.maxPrice == nil
            || SearchPreferences.wholeNumber(fromTypedText: maxPriceText, within: SearchPreferences.maxPriceLimit) != nil
    }

    private var hasMaxPriceBinding: Binding<Bool> {
        Binding { draft.maxPrice != nil } set: {
            draft.maxPrice = $0 ? Self.defaultMaxPrice : nil
            maxPriceText = String(Self.defaultMaxPrice)
        }
    }

    private var maxPriceBinding: Binding<Double> {
        Binding {
            Double(min(draft.maxPrice ?? Self.defaultMaxPrice, SearchPreferences.maxPriceSliderRange.upperBound))
        } set: {
            draft.maxPrice = Int($0)
            maxPriceText = String(Int($0))
        }
    }

    private func findPlace() {
        isFindingPlace = true
        placeError = nil
        Task {
            defer { isFindingPlace = false }
            do {
                draft.place = try await PlaceSearch.find(placeQuery)
            } catch {
                draft.place = nil
                placeError = error.localizedDescription
            }
        }
    }

    private func save() {
        onSave(draft)
        if !isInitialSetup { dismiss() }
    }
}

/// Pick states by tapping them on a map, or from a searchable checklist.
struct StatePickerView: View {
    private enum Mode: String, CaseIterable {
        case map = "Map", list = "List"
    }

    @Binding var selectedCodes: [String]
    @State private var mode = Mode.map
    @State private var searchText = ""

    private var matchingStates: [USState] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return USState.all }
        return USState.all.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.code.caseInsensitiveCompare(query) == .orderedSame }
    }

    var body: some View {
        Group {
            switch mode {
            case .map:
                StateMapView(selectedCodes: $selectedCodes)
                    .safeAreaInset(edge: .bottom) {
                        Text(selectedCodes.isEmpty ? "Tap states to select them." : selectedCodes.map { USState.named($0) }.joined(separator: ", "))
                            .font(TicketFont.printed(size: 15, relativeTo: .subheadline))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .appBarBackground()
                    }
            case .list:
                List(matchingStates) { state in
                    let isSelected = selectedCodes.contains(state.code)
                    Button {
                        selectedCodes = USState.toggling(state.code, in: selectedCodes)
                    } label: {
                        HStack {
                            Text(state.name)
                                .foregroundStyle(.primary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
                .searchable(text: $searchText, prompt: "Search states")
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue.uppercased()) }
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }
            if !selectedCodes.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear") { selectedCodes = [] }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A labeled line on a paper panel, with a value or control at its end.
private struct PanelRow<Trailing: View>: View {
    let label: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
            Spacer(minLength: 12)
            trailing
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

extension View {
    /// A text field printed as a blank to fill in: bold print over an inked line.
    fileprivate func fillInBlank() -> some View {
        font(TicketFont.printed(size: 17, relativeTo: .body, bold: true))
            .padding(.bottom, 4)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .frame(height: 1.5)
                    .opacity(0.7)
            }
    }
}

/// A turned-off button as a solid gray capsule with readable gray text.
private struct TurnedOffButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.secondary)
            .background(Color(.tertiarySystemFill), in: Capsule())
    }
}

#Preview {
    NavigationStack {
        SearchSettingsView(preferences: .makeDefault(), isInitialSetup: true) { _ in }
    }
}
