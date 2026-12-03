import Foundation
import Observation
import UserNotifications

/// When and what to remind the user about a show they're going to.
enum ReminderSchedule {
    /// Reminders arrive at 10 AM the day before the show.
    static let hour = 10
    private static let identifierPrefix = "show-reminder-"

    static func identifier(for concertID: String) -> String { identifierPrefix + concertID }

    static func isReminderIdentifier(_ identifier: String) -> Bool { identifier.hasPrefix(identifierPrefix) }

    /// 10 AM the day before the show, or nil if that moment has already passed.
    static func reminderDate(for concert: Concert, now: Date = .now, calendar: Calendar = .current) -> Date? {
        let parts = concert.localDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let showDay = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let dayBefore = calendar.date(byAdding: .day, value: -1, to: showDay),
              let reminder = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: dayBefore),
              reminder > now
        else { return nil }
        return reminder
    }

    /// What a show's screen says about its reminder.
    enum Note: Equatable {
        case scheduled(Date)
        /// Less than a day away, so the reminder time has already gone by.
        case tooSoon
        case showHasPassed
    }

    static func note(for concert: Concert, now: Date = .now, calendar: Calendar = .current) -> Note {
        if concert.hasHappened(now: now, calendar: calendar) { return .showHasPassed }
        return reminderDate(for: concert, now: now, calendar: calendar).map(Note.scheduled) ?? .tooSoon
    }

    /// Like "Tomorrow: Brent Faiyaz" / "8:00 PM at United Center, Chicago, IL".
    static func message(for concert: Concert) -> (title: String, body: String) {
        let headliner = concert.performerNames.first ?? concert.name
        var details: [String] = []
        if let time = concert.displayTime { details.append(time) }
        if let place = [concert.venueName, concert.cityName].compactMap({ $0 }).joined(separator: ", ").nilIfEmpty {
            details.append("at \(place)")
        }
        let body = details.isEmpty ? "Your show is tomorrow." : details.joined(separator: " ")
        return ("Tomorrow: \(headliner)", body)
    }
}

/// When to remind the user to check an Interested show's price again. Prices from other
/// sites don't update themselves, so a few days after one was checked, the app nudges.
enum PriceCheckSchedule {
    /// Days after a check before the reminder.
    static let daysBetweenChecks = 3
    private static let identifierPrefix = "price-check-"
    /// The notification's key for which show to check, read when it's tapped.
    nonisolated static let concertIDKey = "concertID"

    static func identifier(for concertID: String) -> String { identifierPrefix + concertID }

    static func isReminderIdentifier(_ identifier: String) -> Bool { identifier.hasPrefix(identifierPrefix) }

    /// When to remind: `daysBetweenChecks` after the last check, at 10 AM. If that has
    /// already gone by, the next 10 AM. Nil once the show's day has come, or if the show's
    /// price was never checked on another site.
    static func reminderDate(lastChecked: Date?, for concert: Concert, now: Date = .now, calendar: Calendar = .current) -> Date? {
        guard let lastChecked,
              !concert.hasHappened(now: now, calendar: calendar),
              let due = calendar.date(byAdding: .day, value: daysBetweenChecks, to: lastChecked),
              let dueAt10 = calendar.date(bySettingHour: ReminderSchedule.hour, minute: 0, second: 0, of: due)
        else { return nil }
        var reminder = dueAt10
        if reminder <= now, let next = calendar.nextDate(
            after: now, matching: DateComponents(hour: ReminderSchedule.hour, minute: 0), matchingPolicy: .nextTime
        ) {
            reminder = next
        }
        // Not on or after the show's own day: by then there's nothing left to decide.
        let parts = concert.localDate.split(separator: "-").compactMap { Int($0) }
        if parts.count == 3, let showDay = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
           reminder >= showDay {
            return nil
        }
        return reminder
    }

    /// Like "Check prices: Rhye" / "Last checked 3 days ago on SeatGeek (from $47). Tap to check again."
    /// The days are counted to when the reminder arrives, which can be later than three
    /// days when the check is overdue. Found by the second break-it run: it always said 3.
    static func message(
        for concert: Concert, price: CheckedPrice, remindingAt reminder: Date, calendar: Calendar = .current
    ) -> (title: String, body: String) {
        let headliner = concert.performerNames.first ?? concert.name
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: price.checkedOn), to: calendar.startOfDay(for: reminder)
        ).day ?? daysBetweenChecks
        let ago = days == 1 ? "1 day ago" : "\(days) days ago"
        return (
            "Check prices: \(headliner)",
            "Last checked \(ago) on \(price.site) (from \(price.amount.priceText())). Tap to check again."
        )
    }
}

/// The parts of iOS's notification center the app uses, so tests can swap in a fake.
protocol NotificationScheduling: AnyObject {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func pendingIdentifiers() async -> [String]
    func add(_ request: UNNotificationRequest) async throws
    func removePending(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: NotificationScheduling {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await notificationSettings().authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        (try? await requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func pendingIdentifiers() async -> [String] {
        await pendingNotificationRequests().map(\.identifier)
    }

    func removePending(withIdentifiers identifiers: [String]) {
        removePendingNotificationRequests(withIdentifiers: identifiers)
    }
}

/// Keeps a reminder scheduled for every upcoming show marked Going, and none for anything else.
@Observable
final class ShowReminders {
    /// True when the user has turned notifications off for the app.
    private(set) var notificationsDenied = false

    private let center: NotificationScheduling

    init(center: NotificationScheduling = UNUserNotificationCenter.current()) {
        self.center = center
    }


    /// Brings scheduled reminders in line with the saved shows. Asks for
    /// notification permission the first time there's something to remind about.
    func sync(with shows: [SavedShow], prices: [String: CheckedPrice] = [:], now: Date = .now) async {
        await syncPriceChecks(with: shows, prices: prices, now: now)
        let wanted = shows
            .filter { $0.status == .going }
            .compactMap { show in ReminderSchedule.reminderDate(for: show.concert, now: now).map { (show.concert, $0) } }

        let wantedIDs = Set(wanted.map { ReminderSchedule.identifier(for: $0.0.id) })
        let stale = await center.pendingIdentifiers().filter { ReminderSchedule.isReminderIdentifier($0) && !wantedIDs.contains($0) }
        if !stale.isEmpty { center.removePending(withIdentifiers: stale) }

        guard !wanted.isEmpty, await isAllowedToNotify() else { return }
        for (concert, date) in wanted {
            let message = ReminderSchedule.message(for: concert)
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            // Adding a request with an existing identifier replaces it, so syncing again is safe.
            try? await center.add(request(
                id: ReminderSchedule.identifier(for: concert.id), title: message.title, body: message.body,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            ))
        }
    }

    /// One reminder per upcoming Interested show whose price was checked on another site,
    /// a few days after that check.
    private func syncPriceChecks(with shows: [SavedShow], prices: [String: CheckedPrice], now: Date) async {
        let wanted = shows
            .filter { $0.status == .interested }
            .compactMap { show -> (Concert, CheckedPrice, Date)? in
                guard let price = prices[show.concert.id],
                      let date = PriceCheckSchedule.reminderDate(lastChecked: price.checkedOn, for: show.concert, now: now)
                else { return nil }
                return (show.concert, price, date)
            }
        let wantedIDs = Set(wanted.map { PriceCheckSchedule.identifier(for: $0.0.id) })
        let stale = await center.pendingIdentifiers().filter { PriceCheckSchedule.isReminderIdentifier($0) && !wantedIDs.contains($0) }
        if !stale.isEmpty { center.removePending(withIdentifiers: stale) }

        guard !wanted.isEmpty, await isAllowedToNotify() else { return }
        for (concert, price, date) in wanted {
            let message = PriceCheckSchedule.message(for: concert, price: price, remindingAt: date)
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            try? await center.add(request(
                id: PriceCheckSchedule.identifier(for: concert.id), title: message.title, body: message.body,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false),
                userInfo: [PriceCheckSchedule.concertIDKey: concert.id]
            ))
        }
    }

    private func isAllowedToNotify() async -> Bool {
        let allowed = switch await center.authorizationStatus() {
        case .notDetermined: await center.requestAuthorization()
        case .denied: false
        default: true
        }
        notificationsDenied = !allowed
        return allowed
    }

    private func request(
        id: String, title: String, body: String, trigger: UNNotificationTrigger, userInfo: [String: String] = [:]
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }
}

/// Handles the app's notifications: shows them as banners even while the app is open, and
/// remembers a tapped price-check reminder for the main screen to open.
///
/// One shared object, made the moment the app launches: tapping a notification while the
/// app is closed starts it and delivers the tap right away, before any screen exists, and
/// the notification center only keeps a weak reference to whatever handles it.
@Observable
final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationTaps()

    /// A show whose price-check reminder the user just tapped. Cleared once opened.
    var priceCheckToOpen: String?

    func startHandling() {
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let concertID = response.notification.request.content.userInfo[PriceCheckSchedule.concertIDKey] as? String else { return }
        await MainActor.run { priceCheckToOpen = concertID }
    }
}
