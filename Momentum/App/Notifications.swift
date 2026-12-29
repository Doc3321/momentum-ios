import Foundation
import MomentumKit
import UserNotifications

/// Local morning (premeditation) and evening (review) reminders.
///
/// Scheduled one per day for the next week with stable identifiers, so every
/// reschedule replaces rather than duplicates. Today's is removed as soon as
/// the day is planned / reviewed. No streak or guilt notifications.
enum RitualNotifications {
    static let category = "RITUAL"
    static let openAction = "OPEN"

    static func registerCategory() {
        let open = UNNotificationAction(identifier: openAction, title: "Open", options: [.foreground])
        let category = UNNotificationCategory(identifier: category, actions: [open], intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces every ritual reminder with the plan for the next seven days.
    static func reschedule(timeZone: TimeZone, morning: RitualTime?, evening: RitualTime?, todayPlanned: Bool, todayReviewed: Bool) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("ritual-") }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let plan = ReminderPlanner.plan(
            now: Date(), timeZone: timeZone, morning: morning, evening: evening,
            todayPlanned: todayPlanned, todayReviewed: todayReviewed
        )
        for reminder in plan {
            let content = UNMutableNotificationContent()
            switch reminder.kind {
            case .morning:
                content.title = "Plan your day"
                content.body = "Set an intention and think through what could get in the way."
            case .evening:
                content.title = "Review the day"
                content.body = "Three questions, then decide where each open task goes."
            }
            content.categoryIdentifier = category
            content.userInfo = ["route": reminder.kind.rawValue]
            content.sound = .default
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let components = calendar.dateComponents(in: timeZone, from: reminder.fireAt)
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: DateComponents(
                    calendar: calendar, timeZone: timeZone,
                    year: components.year, month: components.month, day: components.day,
                    hour: components.hour, minute: components.minute
                ),
                repeats: false
            )
            try? await center.add(UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger))
        }
    }

    static func cancelAll() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
}
