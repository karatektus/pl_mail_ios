import XCTest

/// What a tap on the mail widget opens (#29): the list its heading names, a
/// tab of the inbox, a conversation, and a new message. The widget hands the
/// app a link, and the links are what is opened here.
final class WidgetLinkSmokeTests: ServerTestCase {
    private var threadID: String?

    override func prepareServer(_ api: TestServer) throws {
        try api.deliverConversation("From the widget", messages: 1)
        let mail = ["urn:ietf:params:jmap:mail"]
        let found = try api.call(
            "Email/query",
            [
                "accountId": "1", "filter": ["subject": "From the widget"],
                "sort": [["property": "receivedAt", "isAscending": false]], "limit": 1,
            ], using: mail)
        let answer = try api.call(
            "Email/get",
            ["accountId": "1", "ids": found["ids"] ?? [String](), "properties": ["threadId"]],
            using: mail)
        threadID = (answer["list"] as? [[String: Any]])?.first?["threadId"] as? String
    }

    func testTheLinksOpenWhatTheyName() throws {
        let host = try XCTUnwrap(URL(string: TestServer().server)?.host())
        let thread = try XCTUnwrap(threadID)
        try signIn()
        XCTAssertTrue(row("From the widget").waitForExistence(timeout: timeout), "Not listed.")

        try open("plmail://thread?account=\(host)/1&id=\(thread)")
        XCTAssertTrue(
            app.staticTexts["Message 1 of 1."].waitForExistence(timeout: timeout)
                || app.buttons["Forward"].waitForExistence(timeout: 5),
            "The conversation did not open.")
        attach("thread")

        try open("plmail://list?id=unified:sent")
        XCTAssertTrue(
            app.navigationBars["Sent"].waitForExistence(timeout: timeout)
                || app.staticTexts["Sent"].waitForExistence(timeout: 5), "Sent did not open.")
        attach("sent")

        try open("plmail://compose")
        XCTAssertTrue(
            app.buttons["Cancel"].waitForExistence(timeout: timeout), "No new message.")
    }

    private func open(_ link: String) throws {
        // Through the system, as a widget's tap comes. `app.open` would launch
        // the app again, and with it the reset that signs it out.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if ask.waitForExistence(timeout: 2) { ask.tap() }
    }
}
