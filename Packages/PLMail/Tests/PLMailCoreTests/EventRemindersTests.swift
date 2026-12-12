import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

@Suite("Event reminders")
struct EventRemindersTests {
    @Test("RFC 8984 durations read as seconds")
    func durations() {
        #expect(EventReminders.seconds(of: "-PT10M") == -600)
        #expect(EventReminders.seconds(of: "PT0S") == 0)
        #expect(EventReminders.seconds(of: "-P1DT2H") == -93_600)
        #expect(EventReminders.seconds(of: "-P1W") == -604_800)
        #expect(EventReminders.seconds(of: "PT5") == nil)
        #expect(EventReminders.seconds(of: "10M") == nil)
    }

    @Test("display alerts are read; email alerts are the server's")
    func triggers() throws {
        let json = """
            {"a":{"@type":"Alert","trigger":{"@type":"OffsetTrigger","offset":"-PT10M"}},
             "b":{"@type":"Alert","action":"email","trigger":{"@type":"OffsetTrigger","offset":"-PT1H"}},
             "c":{"@type":"Alert","trigger":{"@type":"OffsetTrigger","offset":"PT0S","relativeTo":"end"}},
             "d":{"@type":"Alert","trigger":{"@type":"AbsoluteTrigger","when":"2026-12-12T08:00:00Z"}}}
            """
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let triggers = EventReminders.triggers(value)
        #expect(triggers.map(\.key) == ["a", "c", "d"])
        #expect(triggers.first == .offset(seconds: -600, fromEnd: false, key: "a"))
        #expect(triggers[1] == .offset(seconds: 0, fromEnd: true, key: "c"))
    }

    @Test("only what falls between now and the horizon is planned, soonest first")
    func plan() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var series = CalendarEventSnapshot(
            accountKey: "s/local", eventID: CalendarEventID(rawValue: "3"), title: "Budget call",
            startLocal: "2027-01-15T10:00:00")
        series.alerts = [
            .offset(seconds: -600, fromEnd: false, key: "a"),
            .offset(seconds: -86_400, fromEnd: false, key: "b"),
        ]
        func occurrence(_ id: String, startsIn hours: Double) -> CalendarOccurrenceSnapshot {
            let start = now.addingTimeInterval(hours * 3600)
            return CalendarOccurrenceSnapshot(
                accountKey: "s/local", occurrenceID: CalendarEventID(rawValue: id),
                seriesID: CalendarEventID(rawValue: "3"), recurrenceID: id,
                startLocal: "2027-01-15T10:00:00",
                startsAt: start, endsAt: start.addingTimeInterval(1800), title: "Budget call")
        }
        let planned = EventReminders.plan(
            occurrences: [
                occurrence("o3", startsIn: 400), occurrence("o1", startsIn: 2),
                occurrence("o2", startsIn: 30),
            ],
            series: [series.eventID: series], now: now)

        // o1: the day-before alert is past; o3: both are beyond two weeks.
        #expect(
            planned.map(\.identifier) == [
                "plmail.reminder.s/local/o1/a", "plmail.reminder.s/local/o2/b",
                "plmail.reminder.s/local/o2/a",
            ])
        #expect(planned.first?.fireAt == now.addingTimeInterval(2 * 3600 - 600))
        #expect(planned.first?.day == "2027-01-15")
    }
}
