import SwiftUI
import UIKit

/// An alternate view of the concert list: a month calendar with a "Going" label on dates the
/// user is going to a show, and a star on dates with artists they listen to. Tapping any date
/// lists that day's shows below the calendar.
struct ConcertCalendarView: View {
    let results: ConcertResults
    let onRefresh: () async -> Void

    @Environment(SavedShowsStore.self) private var savedShows
    @Environment(CheckedPricesStore.self) private var checkedPrices
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedDay: String

    init(results: ConcertResults, onRefresh: @escaping () async -> Void) {
        self.results = results
        self.onRefresh = onRefresh
        let today = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        let dayToOpenOn = ConcertCalendar(results: results).dayToOpenOn(today: ConcertCalendar.dayKey(for: today) ?? "")
        _selectedDay = State(initialValue: dayToOpenOn)
    }

    /// Shows the user is going to, with any price they saved, as the list shows them.
    /// Found by the second break-it run: these were shown as saved, without their price.
    private var goingShowsWithPrices: [SavedShow] {
        savedShows.upcoming(.going).map { show in
            SavedShow(
                concert: show.concert.applyingCheckedPrice(checkedPrices.prices[show.concert.id]),
                status: show.status, reason: show.reason, paidPrice: show.paidPrice
            )
        }
    }

    private var selectedDayText: String {
        guard let components = ConcertCalendar.components(forDayKey: selectedDay),
              let date = Calendar.current.date(from: components) else { return selectedDay }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    var body: some View {
        let calendar = ConcertCalendar(results: results, goingShows: goingShowsWithPrices)
        let day = calendar.day(selectedDay)
        List {
            Section {
                ShowCalendar(calendar: calendar, selectedDay: $selectedDay)
                    // UICalendarView recolors the selected date's circle when the appearance
                    // changes but not its number, leaving it unreadable, so start a fresh one.
                    .id(colorScheme)
                    .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                    .listRowSeparator(.hidden)
                    // Straight on the screen's background, not a white row.
                    .listRowBackground(Color.clear)
                Label("Artists you listen to are playing", systemImage: "sparkle")
                    .font(.footnote)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if !day.going.isEmpty {
                showsSection(title: "You're Going", subtitle: selectedDayText, shows: day.going)
            }
            if !day.yourArtists.isEmpty {
                showsSection(title: "Artists You Listen To", subtitle: selectedDayText, shows: day.yourArtists)
            }
            if !day.mightLike.isEmpty {
                showsSection(
                    title: "You Might Like",
                    subtitle: "\(selectedDayText) · other artists in genres you like",
                    shows: day.mightLike
                )
            }
            if day.going.isEmpty && day.yourArtists.isEmpty && day.mightLike.isEmpty {
                ContentUnavailableView(
                    "No Shows on \(selectedDayText)",
                    systemImage: "calendar",
                    description: Text("Nothing here matches your filters. Try another date.")
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .refreshable { await onRefresh() }
    }

    private func showsSection(title: String, subtitle: String, shows: [ConcertCalendar.Show]) -> some View {
        Section {
            ForEach(shows) { show in
                ConcertRow(concert: show.concert, reason: show.reason)
            }
        } header: {
            SectionHeader(title: title, subtitle: subtitle)
        }
    }
}

/// Apple's month calendar, which brings month paging, Dynamic Type, and VoiceOver with it.
private struct ShowCalendar: UIViewRepresentable {
    let calendar: ConcertCalendar
    @Binding var selectedDay: String

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UICalendarView {
        let view = UICalendarView()
        let gregorian = Calendar(identifier: .gregorian)
        view.calendar = gregorian
        view.delegate = context.coordinator
        // Shows are never in the past, and favorites only look about a year ahead.
        let today = Calendar.current.startOfDay(for: .now)
        view.availableDateRange = DateInterval(start: today, end: gregorian.date(byAdding: .year, value: 2, to: today) ?? today)

        let selection = UICalendarSelectionSingleDate(delegate: context.coordinator)
        if var components = ConcertCalendar.components(forDayKey: selectedDay) {
            components.calendar = gregorian
            selection.setSelected(components, animated: false)
            view.visibleDateComponents = components
        }
        view.selectionBehavior = selection
        return view
    }

    func updateUIView(_ view: UICalendarView, context: Context) {
        let previous = context.coordinator.parent.calendar
        context.coordinator.parent = self
        guard previous != calendar else { return }
        let markedDays = previous.daysYouAreGoing + previous.daysWithYourArtists
            + calendar.daysYouAreGoing + calendar.daysWithYourArtists
        let changedDays = Set(markedDays).compactMap { dayKey -> DateComponents? in
            var components = ConcertCalendar.components(forDayKey: dayKey)
            components?.calendar = view.calendar
            return components
        }
        view.reloadDecorations(forDateComponents: changedDays, animated: true)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UICalendarView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
    }

    final class Coordinator: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
        var parent: ShowCalendar

        init(parent: ShowCalendar) {
            self.parent = parent
        }

        func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
            guard let dayKey = ConcertCalendar.dayKey(for: dateComponents) else { return nil }
            let day = parent.calendar.day(dayKey)
            if !day.going.isEmpty {
                return .customView {
                    let label = UILabel()
                    label.text = ShowStatus.going.label
                    label.font = .systemFont(ofSize: 11, weight: .bold)
                    label.textColor = .tintColor
                    return label
                }
            }
            return day.yourArtists.isEmpty ? nil : .image(UIImage(systemName: "sparkle"), color: .tintColor, size: .medium)
        }

        func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {
            guard let dateComponents, let dayKey = ConcertCalendar.dayKey(for: dateComponents) else { return }
            parent.selectedDay = dayKey
        }
    }
}
