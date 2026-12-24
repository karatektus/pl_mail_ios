import XCTest

/// Answering a mail: which answer comes first and whom it copies in (#20).
final class ReplySmokeTests: ServerTestCase {
    override func prepareServer(_ api: TestServer) throws {
        try api.preferences(["replyAllByDefault": true])
    }

    override func tearDownWithError() throws {
        try? TestServer().preferences(["replyAllByDefault": false])
    }

    /// The seeded mail is addressed to somebody other than the account, so
    /// the server says Reply all adds them.
    func testReplyAllComesFirstAndShowsItsCc() throws {
        try signIn()
        scrollToRow("E2E Read Me").tap()

        let all = app.buttons["Reply all"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: timeout), "Reply all was not offered.")
        let single = app.buttons["Reply"].firstMatch
        XCTAssertTrue(single.exists, "Reply went missing beside it.")
        XCTAssertLessThan(all.frame.minX, single.frame.minX, "Reply all does not come first.")
        XCTAssertGreaterThan(all.frame.width, single.frame.width)
        attach("reply-bar")
        all.tap()

        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: timeout))
        let copied = app.textFields.matching(
            NSPredicate(format: "value CONTAINS %@", "e2e@plmail.test")
        ).firstMatch
        XCTAssertTrue(copied.waitForExistence(timeout: timeout), "The Cc is not on screen.")
        attach("reply-all")
    }
}
