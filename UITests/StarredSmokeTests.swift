import XCTest

/// Starred in the sidebar (#28).
final class StarredSmokeTests: ServerTestCase {
    private let mail = ["urn:ietf:params:jmap:mail"]
    private var ids: [String] = []

    override func prepareServer(_ api: TestServer) throws {
        let found = try api.call(
            "Email/query",
            ["accountId": "1", "filter": ["subject": "E2E Conversation"]], using: mail)
        ids = try XCTUnwrap(found["ids"] as? [String])
        try star(false, last: true, api)
        try star(true, last: false, api)
    }

    override func tearDownWithError() throws {
        try star(false, last: true, TestServer())
    }

    private func star(_ on: Bool, last: Bool, _ api: TestServer) throws {
        var update: [String: Any] = [:]
        for id in last ? ids : Array(ids.suffix(1)) {
            update[id] = ["keywords/$flagged": on ? true as Any : NSNull()]
        }
        try api.call("Email/set", ["accountId": "1", "update": update], using: mail)
    }

    func testTheListHoldsStarredMailAndLosesItWithTheStar() throws {
        try signIn()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let starred = app.staticTexts["Starred"].firstMatch
        XCTAssertTrue(starred.waitForExistence(timeout: timeout), "No Starred in the sidebar.")
        attach("sidebar")
        starred.tap()

        // Named after the seeded thread, which is the oldest of that subject.
        let conversation = row("E2E Conversation")
        _ = conversation.waitForExistence(timeout: 8)
        attach("starred")
        XCTAssertTrue(conversation.waitForExistence(timeout: timeout), "No starred mail.")

        conversation.press(forDuration: 1)
        let unstar = app.buttons["Remove star"].firstMatch
        XCTAssertTrue(unstar.waitForExistence(timeout: timeout))
        unstar.tap()
        XCTAssertTrue(conversation.waitForNonExistence(timeout: timeout), "The row stayed.")
    }
}
