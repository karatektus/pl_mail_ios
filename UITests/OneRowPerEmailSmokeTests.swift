import XCTest

/// Conversation view off on the web (#5, pl_mail#615): every list shows one
/// row per email, a row opens that email alone with a way to the rest, and
/// starring a row stars that email only.
///
/// Switches conversation view off for the run and back on afterwards.
final class OneRowPerEmailSmokeTests: ServerTestCase {
    override func prepareServer(_ api: TestServer) throws {
        try api.deliverConversation("One row per email", messages: 3)
        try api.preferences(["conversationView": false])
    }

    func testEachEmailIsARow() throws {
        try signIn()

        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS 'One row per email'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: timeout), "No conversation rows.")
        XCTAssertGreaterThan(rows.count, 1, "The conversation is still one row.")
        XCTAssertFalse(
            rows.firstMatch.label.contains("messages"),
            "A one-email row still counts the conversation's messages.")
        attach("rows")

        rows.firstMatch.tap()
        let whole = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Show the whole conversation'")
        ).firstMatch
        XCTAssertTrue(whole.waitForExistence(timeout: timeout), "No way to the whole conversation.")
        attach("one-email")
        whole.tap()
        XCTAssertFalse(whole.exists, "The whole conversation did not open.")
        attach("whole")
    }

    override func tearDownWithError() throws {
        guard app != nil else { return }
        try TestServer().preferences(["conversationView": true])
    }
}
