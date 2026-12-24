import XCTest

/// Sender pictures against a real server (Android #118): a message from
/// another plMail user with a profile picture shows it in the list and the
/// reader instead of initials.
///
/// The avatar is hidden from accessibility, so the screenshots are the check:
/// a picture where a user support@plmail.test with one is on the server, the
/// initials elsewhere.
final class SenderPicturesSmokeTests: ServerTestCase {
    override func prepareServer(_ api: TestServer) throws {
        try api.deliverConversation(
            "Lunch on Friday?", messages: 1, from: "Support <support@plmail.test>")
    }

    func testASenderPictureIsShownInTheListAndTheReader() throws {
        try signIn()

        let row = app.staticTexts["Lunch on Friday?"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "The message is not listed.")
        Thread.sleep(forTimeInterval: 2)
        attach("list")

        row.tap()
        XCTAssertTrue(
            app.staticTexts["support@plmail.test"].waitForExistence(timeout: timeout),
            "The message did not open.")
        Thread.sleep(forTimeInterval: 1)
        attach("reader")
    }
}
