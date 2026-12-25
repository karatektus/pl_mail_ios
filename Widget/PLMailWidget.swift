import PLMailCore
import SwiftUI
import WidgetKit

// MARK: - The calendar

/// Today's remaining events, from the same shared defaults.
///
/// **In the existing extension, deliberately.** A second app-extension target
/// could not be signed by a free Apple ID, and the rule here is that the app
/// builds clean today and stays that way; another `Widget` in the bundle that
/// already exists costs no provisioning at all.
struct CalendarEntry: TimelineEntry {
    let date: Date
    let state: SharedCalendarState?
}

struct CalendarProvider: TimelineProvider {
    func placeholder(in context: Context) -> CalendarEntry {
        CalendarEntry(
            date: .now,
            state: SharedCalendarState(
                upcoming: [
                    SharedCalendarEvent(
                        id: "1", title: "Standup", timeText: "09:00 – 09:15",
                        colourHex: "#2563eb", calendarName: "Work",
                        startsAt: .now, endsAt: .now.addingTimeInterval(900))
                ],
                dayKey: "", hasCalendar: true))
    }

    func getSnapshot(in context: Context, completion: @escaping (CalendarEntry) -> Void) {
        completion(CalendarEntry(date: .now, state: SharedCalendarStore.read()))
    }

    /// **Cut at real event boundaries, not on a cadence.**
    ///
    /// A calendar widget is one of the very few that knows exactly when its
    /// content changes: an event ends, and it should leave the list. Asking
    /// every fifteen minutes would redraw an unchanged screen dozens of times a
    /// day and still leave a finished meeting at the top for a quarter of an
    /// hour. The last entry is the next midnight, so a day with nothing left in
    /// it turns over rather than showing yesterday for ever.
    func getTimeline(in context: Context, completion: @escaping (Timeline<CalendarEntry>) -> Void) {
        let state = SharedCalendarStore.read()
        let midnight =
            Calendar.current.nextDate(
                after: .now, matching: DateComponents(hour: 0, minute: 0),
                matchingPolicy: .nextTime) ?? .now.addingTimeInterval(3600)

        let points = CalendarWidgetPlan.refreshPoints(
            for: state?.upcoming ?? [], after: .now, nextMidnight: midnight)

        completion(
            Timeline(
                entries: points.map { CalendarEntry(date: $0, state: state) },
                policy: .after(midnight)))
    }
}

struct CalendarWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalendarEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            inlineSummary

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if let next {
                    Text(next.title).font(.headline).lineLimit(1)
                    Text(next.timeText).font(.caption)
                } else {
                    inlineSummary.font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        default:
            VStack(alignment: .leading, spacing: 4) {
                ForEach(events.prefix(family == .systemSmall ? 1 : 4)) { event in
                    row(event)
                }

                if events.isEmpty {
                    Text(emptyLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                // Said outright rather than implied, exactly as the unread
                // widget says it. A list with no age on it will eventually be
                // wrong with total confidence.
                footnote
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ event: SharedCalendarEvent) -> some View {
        HStack(alignment: .top, spacing: 6) {
            // The calendar's colour, and never the only thing carrying the
            // meaning: the title and the time are both there, and an event on a
            // calendar with no colour draws the same bar in the widget's own
            // tint rather than vanishing.
            RoundedRectangle(cornerRadius: 1.5)
                .fill(swatch(event.colourHex))
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 0) {
                Text(event.title).font(.caption.weight(.medium)).lineLimit(1)
                Text(event.timeText).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(height: 26)
        .accessibilityElement(children: .combine)
        // Verbatim: both halves are the user's own data, and a catalogue
        // lookup on them would ask for a key per event.
        .accessibilityLabel(Text(verbatim: "\(event.title), \(event.timeText)"))
    }

    /// `#rrggbb`, validated strictly, and the widget's own tint where it does
    /// not parse. Never an invented grey: a bar in a colour the user did not
    /// choose, beside one in a colour they did, is worse than no colour at all
    /// — so the fallback is deliberately the app's tint rather than a
    /// pseudo-calendar colour.
    private func swatch(_ hex: String?) -> Color {
        guard let hex, let colour = CalendarColour(hex: hex) else { return .accentColor }

        return Color(red: colour.red, green: colour.green, blue: colour.blue)
    }

    private var events: [SharedCalendarEvent] { entry.state?.upcoming ?? [] }
    private var next: SharedCalendarEvent? { events.first }

    /// Four genuinely different situations, and none of them is "no events".
    ///
    /// Without an App Group — every build signed by a free Apple ID — this
    /// extension cannot see the app's state at all, and a confident "Nothing
    /// today" there would be a lie. **In the Simulator a group container
    /// resolves without the entitlement**, so this cannot be detected
    /// programmatically and the honest fallback is to say what is missing
    /// whenever there is no state to draw.
    private var footnote: Text {
        if SharedMailStore.isShared == false {
            return Text(.core("Needs a paid developer account"))
        }

        guard let state = entry.state else { return Text(.core("Open plMail to sign in")) }

        return Text(state.updatedAt.formatted(.relative(presentation: .named)))
    }

    private var emptyLine: LocalizedStringResource {
        guard let state = entry.state else { return .core("No calendar loaded") }

        return state.hasCalendar
            ? .core("Nothing left today") : .core("This server has no calendar")
    }

    private var inlineSummary: Text {
        guard entry.state != nil else { return Text(verbatim: "plMail") }

        guard let next else { return Text(.core("Nothing left today")) }

        return Text(verbatim: "\(next.timeText) \(next.title)")
    }
}

struct PLMailCalendarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "de.plmail.calendar", provider: CalendarProvider()) { entry in
            CalendarWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(String(localized: .core("Today's events")))
        .description(String(localized: .core("What is left on your calendar today.")))
        // The Lock Screen families are the best surface a calendar has, and the
        // cheapest: one line that is right most of the time beats an app icon.
        .supportedFamilies([
            .systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline,
        ])
    }
}

@main
struct PLMailWidgetBundle: WidgetBundle {
    var body: some Widget {
        PLMailWidget()
        PLMailCalendarWidget()
    }
}
