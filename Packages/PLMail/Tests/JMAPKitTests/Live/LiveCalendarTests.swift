import Foundation
import Testing

@testable import JMAPKit

/// Against a running plMail, and only when one is named:
///
///     PLMAIL_LIVE_URL=http://127.0.0.1:8095 PLMAIL_LIVE_TOKEN=plmail_… swift test --filter Live
///
/// Everything else here runs against captured fixtures; this is the check that
/// the fixtures still describe the server (the vendor calendars URN went
/// away under them once, pl_mail_ios#10).
enum LiveServer {
    static var client: JMAPClient? {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["PLMAIL_LIVE_URL"].flatMap(URL.init(string:)),
            let token = env["PLMAIL_LIVE_TOKEN"], let host = url.host()
        else { return nil }
        return JMAPClient(
            discoveryURL: url.appending(path: ".well-known/jmap"),
            credential: .appPassword(token),
            transport: URLSessionTransport(host: host))
    }
}

@Suite("Live server: calendars", .enabled(if: LiveServer.client != nil))
struct LiveCalendarTests {
    @Test("an event written in the draft's shape comes back in it, and is deleted")
    func roundTrip() async throws {
        let client = try #require(LiveServer.client)
        let session = try await client.session()
        let accountID = try #require(session.calendarAccountIDs.first)

        var builder = RequestBuilder(session: session)
        let calendars = builder.add(CalendarGet(accountID: accountID))
        let calendarList = try await client.send(builder).result(of: calendars).list
        let calendar = try #require(calendarList.first { $0.myRights?.mayAddItems == true })

        let start = LocalDateTime(year: 2026, month: 12, day: 14, hour: 9, minute: 0, second: 0)
        var create = RequestBuilder(session: session)
        let createCall = create.add(
            CalendarEventSet(
                accountID: accountID,
                create: [
                    "a": NewCalendarEvent(
                        calendarID: calendar.id, title: "iOS live check", start: start,
                        duration: "PT30M",
                        recurrenceRule: RecurrenceRule(frequency: "weekly", count: 3))
                ]))
        let createResult = try await client.send(create).result(of: createCall)
        let created = try #require(createResult.created?["a"])
        #expect(created.calendarID == calendar.id)

        var read = RequestBuilder(session: session)
        let get = read.add(CalendarEventGet(accountID: accountID, ids: .value([created.id])))
        let events = try await client.send(read).result(of: get).list
        let event = try #require(events.first)
        #expect(event.calendarID == calendar.id)
        #expect(event.recurrenceRules?.first?.frequency == "weekly")
        #expect(event.isRecurring == true)
        #expect(event.start == start)

        var destroy = RequestBuilder(session: session)
        let gone = destroy.add(CalendarEventSet(accountID: accountID, destroy: [created.id]))
        let destroyResult = try await client.send(destroy).result(of: gone)
        #expect(destroyResult.destroyed == [created.id])
    }
}
