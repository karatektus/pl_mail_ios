import XCTest

/// Where a new event can go (#35). Needs an account with two calendars that
/// take events, none of them the default, and a hidden one named "Old club".
final class EntryDestinationSmokeTests: ServerTestCase {
    override func prepareServer(_ api: TestServer) throws {
        let found = try api.call(
            "Calendar/get", ["accountId": "local"], using: ["urn:ietf:params:jmap:calendars"])
        let calendars = found["list"] as? [[String: Any]] ?? []
        try XCTSkipIf(
            calendars.contains { $0["name"] as? String == "Old club" } == false,
            "The test account has no hidden calendar.")
    }

    func testANewEventAsksForItsCalendarAndHidesTheHiddenOnes() throws {
        try signIn()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Calendar"].firstMatch.tap()
        let new = app.buttons["New event"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: timeout), "No way to add an event.")
        new.tap()

        let picker = app.buttons["event-calendar"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: timeout), "No calendar to choose.")
        XCTAssertTrue(
            "\(picker.label) \(picker.value ?? "")".contains("Choose a calendar"),
            "A calendar was chosen for the user: \(picker.label) \(picker.value ?? "")")
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save'")).firstMatch
        XCTAssertFalse(save.isEnabled)
        attach("event-no-calendar")

        picker.tap()
        XCTAssertTrue(app.buttons["Work"].firstMatch.waitForExistence(timeout: timeout))
        XCTAssertFalse(app.buttons["Old club"].exists, "A hidden calendar is listed.")
        app.buttons["Work"].firstMatch.tap()

        app.switches["event-show-hidden"].firstMatch.switches.firstMatch.tap()
        picker.tap()
        let hidden = app.buttons["Old club"].firstMatch
        XCTAssertTrue(hidden.waitForExistence(timeout: timeout), "Still hidden after the tick.")
        attach("event-hidden-listed")
    }
}
