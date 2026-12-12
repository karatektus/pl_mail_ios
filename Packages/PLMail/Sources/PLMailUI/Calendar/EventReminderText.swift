#if os(iOS)

public import Foundation
public import PLMailCore

/// The words on a calendar reminder; here because the catalogue is.
public enum EventReminderText {
    /// Posted when the switch in Settings changes, so the app replans.
    public static let changed = Notification.Name("plmail.eventReminders.changed")

    public static func title(_ planned: EventReminders.Planned) -> String {
        planned.title.isEmpty ? String(localized: .ui("Event")) : planned.title
    }

    public static func body(_ planned: EventReminders.Planned, now: Date = .now) -> String {
        let calendar = Calendar.current
        if planned.isAllDay {
            if calendar.isDate(planned.startsAt, inSameDayAs: now) {
                return String(localized: .ui("Today, all day"))
            }
            return planned.startsAt.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        let time = planned.startsAt.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(planned.startsAt, inSameDayAs: now) {
            return String(localized: .ui("Today at \(time)"))
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
            calendar.isDate(planned.startsAt, inSameDayAs: tomorrow)
        {
            return String(localized: .ui("Tomorrow at \(time)"))
        }
        return planned.startsAt.formatted(
            .dateTime.weekday(.abbreviated).day().month().hour().minute())
    }
}

#endif
