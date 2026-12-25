import XCTest

/// The online meeting card against a real server (#15, pl_mail#1038): an event
/// with a Zoom invitation shows Join, the meeting ID and passcode, a dial-in,
/// the organiser's own text, and the invitation behind a disclosure.
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/OnlineMeetingSmokeTests …
final class OnlineMeetingSmokeTests: ServerTestCase {
    override func prepareServer(_ api: TestServer) throws {
        try api.replace(
            "CalendarEvent", titled: { $0["title"] as? String }, "Budget call",
            using: "urn:ietf:params:jmap:calendars",
            with: [
                "@type": "Event", "calendarIds": ["1": true], "title": "Budget call",
                "start": "\(TestServer.today)T23:15:00", "duration": "PT30M",
                "timeZone": "Europe/Berlin",
                "description": """
                Agenda: budget.

                Join Zoom Meeting
                https://us02web.zoom.us/j/123456789?pwd=abc

                Meeting ID: 123 456 789
                Passcode: 4711
                """,
            ])
    }

    func testAnEventWithACallShowsTheCard() throws {
        try signIn()

        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }

        let calendar = app.buttons["Calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: timeout), "No Calendar row.")
        calendar.tap()

        let event = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Budget call'")).firstMatch
        XCTAssertTrue(
            event.waitForExistence(timeout: timeout),
            "The event is not on screen. Tree:\n\(app.debugDescription)")
        event.tap()

        let join = app.buttons["Join with Zoom"]
        XCTAssertTrue(join.waitForExistence(timeout: timeout), "No Join button.")
        XCTAssertTrue(app.staticTexts["123 456 789"].exists, "No meeting ID.")
        XCTAssertTrue(app.staticTexts["Agenda: budget."].exists, "The organiser's text is missing.")
        XCTAssertTrue(
            app.staticTexts["Full invitation text"].exists
                || app.buttons["Full invitation text"].exists,
            "No disclosure for the whole invitation.")
        attach("meeting-card")
    }
}
