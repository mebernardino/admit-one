import SwiftUI

/// The main screen's More menu: laid out like an iOS menu (frosted glass, rows with
/// icons, checkmarks for what's on), but printed in the app's header type.
struct MoreMenuPanel: View {
    @Binding var savesPricesAutomatically: Bool
    @Binding var appearance: Appearance
    @Binding var priceSite: TicketSite
    let showTopArtists: () -> Void
    let showTutorial: () -> Void
    let logOut: () -> Void

    /// A choice shown as one row with the current pick, which opens to list its options,
    /// like a submenu in an iOS menu. Only one is open at a time.
    private enum Choice { case priceSite, appearance }
    @State private var openChoice: Choice?

    var body: some View {
        VStack(spacing: 0) {
            AppMenuRow(title: "Your Top Artists", systemImage: "music.mic", action: showTopArtists)
            Divider()
            AppMenuRow(title: "Save Prices Automatically", systemImage: "bolt", isChecked: savesPricesAutomatically) {
                savesPricesAutomatically.toggle()
            }
            Divider()
            AppMenuRow(title: "Show Tutorial", systemImage: "questionmark.circle", action: showTutorial)
            AppMenuGroupGap()
            choiceRow(.priceSite, title: "Price Site", systemImage: "tag", value: priceSite.rawValue)
            if openChoice == .priceSite {
                ForEach(TicketSite.allCases) { site in
                    Divider().padding(.leading, 48)
                    AppMenuRow(title: site.rawValue, isChecked: priceSite == site) {
                        priceSite = site
                        close()
                    }
                    .padding(.leading, 24)
                }
            }
            Divider()
            choiceRow(.appearance, title: "Appearance", systemImage: icon(for: appearance), value: appearance.label)
            if openChoice == .appearance {
                ForEach(Appearance.allCases) { option in
                    Divider().padding(.leading, 48)
                    AppMenuRow(title: option.label, systemImage: icon(for: option), isChecked: appearance == option) {
                        appearance = option
                        close()
                    }
                    .padding(.leading, 24)
                }
            }
            AppMenuGroupGap()
            AppMenuRow(title: "Log Out", systemImage: "rectangle.portrait.and.arrow.right", action: logOut)
                .foregroundStyle(.red)
        }
        .appMenuPanel(width: 290)
    }

    /// One row for a choice: its name, the current pick in small print, and an arrow
    /// that turns down while its options are showing.
    private func choiceRow(_ choice: Choice, title: String, systemImage: String, value: String) -> some View {
        let isOpen = openChoice == choice
        return Button {
            withAnimation(.snappy(duration: 0.25)) { openChoice = isOpen ? nil : choice }
        } label: {
            HStack(spacing: 10) {
                // Lines up with the rows that have room for a checkmark.
                Color.clear.frame(width: 14, height: 1)
                Image(systemName: systemImage)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title.uppercased())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(value)
                    .font(TicketFont.printed(size: 13, relativeTo: .caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(value)
        .accessibilityHint(isOpen ? "Hides the choices" : "Shows the choices")
    }

    private func close() {
        withAnimation(.snappy(duration: 0.25)) { openChoice = nil }
    }

    private func icon(for option: Appearance) -> String {
        switch option {
        case .system: "iphone"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

/// The concert list's sort menu, in the same style as the More menu: each order with a
/// line saying what decides it, and a checkmark beside the one in use.
struct SortMenuPanel: View {
    @Binding var sort: ConcertSort
    let onChoose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            AppMenuHeading(title: "Sort By")
            ForEach(ConcertSort.allCases) { option in
                if option != ConcertSort.allCases.first { Divider() }
                AppMenuRow(title: option.label, subtitle: option.explanation, isChecked: sort == option) {
                    sort = option
                    onChoose()
                }
            }
        }
        .appMenuPanel(width: AppMenuLayout.sortMenuWidth)
    }
}

/// One choice in the app's menus, with room on the left for a checkmark like an iOS menu's.
struct AppMenuRow: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    var isChecked = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .opacity(isChecked ? 1 : 0)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                if let systemImage {
                    Image(systemName: systemImage)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.uppercased())
                    if let subtitle {
                        Text(subtitle)
                            .font(TicketFont.printed(size: 13, relativeTo: .caption))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, subtitle == nil ? 0 : 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

/// A small heading over a group of choices.
struct AppMenuHeading: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(TicketFont.headline(size: 14, relativeTo: .caption))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The wider gap iOS menus put between groups of choices.
struct AppMenuGroupGap: View {
    var body: some View {
        Rectangle()
            .fill(.primary.opacity(0.08))
            .frame(height: 8)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The frosted-glass card the app's menus sit on, in the headers' tall print.
    func appMenuPanel(width: CGFloat) -> some View {
        font(TicketFont.headline(size: 19, relativeTo: .body))
            .padding(.vertical, 6)
            .frame(width: width)
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
            .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
            .accessibilityAddTraits(.isModal)
    }
}
