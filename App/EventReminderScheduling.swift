import OSLog
import PLMailCore
import PLMailUI
import UserNotifications

/// Calendar reminders (Android #120), planned on the device.
///
/// The server delivers alerts by push and has no APNs sender, so iOS plans
/// them here instead: the next two weeks of the events' own alerts, as local
/// notifications. A replan replaces the set — same identifier, same reminder
/// — and takes away the ones no longer asked for (an event moved, an alert
/// removed, the switch turned off).
extension AppModel {
    private static let reminderLogger = Logger(subsystem: "de.plmail", category: "reminders")
    /// One two-week query per quarter of an hour at most: this audience runs
    /// the server on a Raspberry Pi.
    private static var lastReminderFetch: Date?

    private static var reminderRun: Task<Void, Never>?

    /// One run at a time: two interleaved replans could each take away what
    /// the other just added.
    func scheduleReminders(fetch: Bool) async {
        let previous = Self.reminderRun
        let run = Task { @MainActor [weak self] in
            await previous?.value
            await self?.replanReminders(fetch: fetch)
        }
        Self.reminderRun = run
        await run.value
    }

    private func replanReminders(fetch: Bool) async {
        guard let calendar else { return }
        var fetch = fetch
        if fetch, let last = Self.lastReminderFetch, Date.now.timeIntervalSince(last) < 900 {
            fetch = false
        }
        if fetch { Self.lastReminderFetch = .now }
        let center = UNUserNotificationCenter.current()
        let planned = EventReminders.isEnabled ? await calendar.upcomingReminders(fetch: fetch) : []

        let wanted = Set(planned.map(\.identifier))
        let pending = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix(EventReminders.identifierPrefix) }
        center.removePendingNotificationRequests(
            withIdentifiers: pending.filter { wanted.contains($0) == false })

        for reminder in planned {
            let content = UNMutableNotificationContent()
            content.title = EventReminderText.title(reminder)
            content.body = EventReminderText.body(reminder, now: reminder.fireAt)
            content.sound = .default
            content.threadIdentifier = "plmail.reminders"
            content.interruptionLevel = .timeSensitive
            content.userInfo = [EventReminders.dayKey: reminder.day]
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: reminder.fireAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            do {
                try await center.add(
                    UNNotificationRequest(
                        identifier: reminder.identifier, content: content, trigger: trigger))
            } catch {
                Self.reminderLogger.error(
                    "A reminder could not be scheduled: \(error.localizedDescription)")
            }
        }
        Self.reminderLogger.notice("\(planned.count) reminders scheduled (fetched: \(fetch)).")
    }

    /// A tap on a reminder: the calendar, on the event's day.
    func openReminder(_ info: [AnyHashable: Any]) -> Bool {
        guard let key = info[EventReminders.dayKey] as? String else { return false }
        CalendarIntentRouter.shared.request(.show(CalendarDay(key: key)))
        return true
    }
}
