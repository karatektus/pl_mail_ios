import XCTest

/// Labels switched off by an administrator (#31): nothing offers to make one.
/// Skips on a server that allows them, which only its admin pages can change.
final class LabelPolicySmokeTests: ServerTestCase {
    override func prepareServer(_ api: TestServer) throws {
        let capabilities = try api.session()["capabilities"] as? [String: [String: Any]]
        let policies = capabilities?["urn:plmail:params:jmap:policies"]
        let features = policies?["features"] as? [String: Bool]
        try XCTSkipIf(features?["labels"] != false, "Labels are allowed on this server.")
    }

    func testNoLabelCanBeMade() throws {
        try signIn()
        scrollToRow("E2E Conversation").press(forDuration: 1.2)
        let labels = app.buttons["Labels"].firstMatch
        XCTAssertTrue(labels.waitForExistence(timeout: timeout))
        labels.tap()

        let search = app.searchFields["Filter labels"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: timeout), "The field still offers to add.")
        search.tap()
        search.typeText("Brand new")
        XCTAssertFalse(app.buttons["Create “Brand new” and apply it"].waitForExistence(timeout: 2))
        attach("picker")
    }
}
