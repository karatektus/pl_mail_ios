import Foundation
import JMAPKit

/// Calendar reminders as local notifications (Android #120).
///
/// plMail delivers an alert by push, and there is no APNs sender on the
/// server, so on iOS the device plans them itself: the events' own RFC 8984
/// alerts against the occurrences already cached, for the next two weeks.
/// Only `display` alerts; an `email` alert is the server's to send.
public enum EventReminders {
    public enum Trigger: Hashable, Sendable {
        /// Seconds from the start (or the end), negative for before.
        case offset(seconds: Int, fromEnd: Bool, key: String)
        case absolute(Date, key: String)

        public var key: String {
            switch self {
            case .offset(_, _, let key), .absolute(_, let key): key
            }
        }
    }

    public struct Planned: Hashable, Sendable {
        /// Stable across replans, so a reschedule replaces rather than stacks.
        public var identifier: String
        public var fireAt: Date
        public var title: String
        public var startsAt: Date
        public var isAllDay: Bool
        /// The occurrence's day, `YYYY-MM-DD`, for the tap.
        public var day: String
    }

    public static let identifierPrefix = "plmail.reminder."
    /// iOS keeps 64 pending notifications per app; leave room for the rest.
    public static let maximum = 48
    public static let horizon: TimeInterval = 14 * 24 * 3600
    /// The `userInfo` key carrying the occurrence's day.
    public static let dayKey = "plmail.reminder.day"

    private static let enabledKey = "plmail.notify.eventReminders"

    /// On unless switched off in Settings.
    public static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static func triggers(fromJSON data: Data?) -> [Trigger] {
        guard let data, let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return []
        }
        return triggers(value)
    }

    public static func triggers(_ alerts: JSONValue?) -> [Trigger] {
        guard let byKey = alerts?.objectValue else { return [] }
        return byKey.keys.sorted().compactMap { key -> Trigger? in
            guard let alert = byKey[key]?.objectValue else { return nil }
            if let action = alert["action"]?.stringValue, action != "display" { return nil }
            guard let trigger = alert["trigger"]?.objectValue else { return nil }
            switch trigger["@type"]?.stringValue {
            case "AbsoluteTrigger":
                guard let when = trigger["when"]?.stringValue,
                    let date = ISO8601DateFormatter().date(from: when)
                else { return nil }
                return .absolute(date, key: key)
            case "OffsetTrigger", nil:
                guard let offset = trigger["offset"]?.stringValue, let seconds = seconds(of: offset)
                else {
                    return nil
                }
                return .offset(
                    seconds: seconds, fromEnd: trigger["relativeTo"]?.stringValue == "end", key: key
                )
            default:
                return nil
            }
        }
    }

    /// An RFC 8984 SignedDuration (`-PT10M`, `-P1DT2H`, `PT0S`) in seconds.
    static func seconds(of text: String) -> Int? {
        var rest = Substring(text.uppercased())
        var sign = 1
        if rest.first == "-" {
            sign = -1
            rest = rest.dropFirst()
        } else if rest.first == "+" {
            rest = rest.dropFirst()
        }
        guard rest.first == "P" else { return nil }
        rest = rest.dropFirst()
        var total = 0
        var number = ""
        var inTime = false
        for character in rest {
            if character.isNumber {
                number.append(character)
                continue
            }
            if character == "T" {
                inTime = true
                continue
            }
            guard let value = Int(number) else { return nil }
            number = ""
            switch (character, inTime) {
            case ("W", false): total += value * 604_800
            case ("D", false): total += value * 86_400
            case ("H", true): total += value * 3_600
            case ("M", true): total += value * 60
            case ("S", true): total += value
            default: return nil
            }
        }
        return number.isEmpty ? sign * total : nil
    }

    /// The reminders due after `now` and within the horizon, soonest first.
    public static func plan(
        occurrences: [CalendarOccurrenceSnapshot],
        series: [CalendarEventID: CalendarEventSnapshot],
        now: Date
    ) -> [Planned] {
        var planned: [Planned] = []
        for occurrence in occurrences where occurrence.endsAt > now.addingTimeInterval(-86_400) {
            guard let event = series[occurrence.seriesID], event.alerts.isEmpty == false,
                event.status != "cancelled"
            else { continue }
            for trigger in event.alerts {
                let fireAt: Date
                switch trigger {
                case .absolute(let date, _): fireAt = date
                case .offset(let seconds, let fromEnd, _):
                    fireAt = (fromEnd ? occurrence.endsAt : occurrence.startsAt).addingTimeInterval(
                        TimeInterval(seconds))
                }
                guard fireAt > now, fireAt <= now.addingTimeInterval(horizon) else { continue }
                planned.append(
                    Planned(
                        identifier:
                            "\(identifierPrefix)\(occurrence.accountKey)/\(occurrence.occurrenceID.rawValue)/\(trigger.key)",
                        fireAt: fireAt, title: event.title, startsAt: occurrence.startsAt,
                        isAllDay: event.showWithoutTime,
                        day: String(occurrence.startLocal.prefix(10))))
            }
        }
        return Array(planned.sorted { $0.fireAt < $1.fireAt }.prefix(maximum))
    }
}
