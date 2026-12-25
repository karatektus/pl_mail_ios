import XCTest

/// Several unified inboxes against a real server (pl_mail#265, #2): each is a
/// sidebar row in the web's order, the app stands on the first, and another
/// opens its own list under its own name.
///
/// Makes a second one called "Work" for the run.
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/UnifiedInboxesSmokeTests …
final class UnifiedInboxesSmokeTests: ServerTestCase {
    private let unified = ["urn:plmail:params:jmap:unifiedinboxes"]
    private var workID: String?

    override func prepareServer(_ api: TestServer) throws {
        let answer = try api.call(
            "UnifiedInbox/set",
            ["accountId": "1", "create": ["w": ["name": "Work", "accountIds": ["1"]]]],
            using: unified)
        workID = (answer["created"] as? [String: [String: Any]])?["w"]?["id"] as? String
        XCTAssertNotNil(workID, "\(answer)")
    }

    override func tearDownWithError() throws {
        guard let workID else { return }
        try TestServer().call(
            "UnifiedInbox/set", ["accountId": "1", "destroy": [workID]], using: unified)
    }

    func testEachInboxIsARowAndOpensItsOwnList() throws {
        try signIn()

        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: timeout), "The list never appeared.")

        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }

        let work = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Work,'"))
            .firstMatch
        XCTAssertTrue(
            work.waitForExistence(timeout: timeout),
            "No Work inbox row. Tree:\n\(app.debugDescription)")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Inbox'")).firstMatch
                .exists,
            "The first inbox's row is missing.")
        attach("sidebar")

        work.tap()
        XCTAssertTrue(
            app.navigationBars["Work"].waitForExistence(timeout: timeout)
                || app.staticTexts["Work"].waitForExistence(timeout: 5),
            "The Work list is not titled Work.")
        XCTAssertTrue(
            list.buttons.element(boundBy: 0).waitForExistence(timeout: timeout),
            "The Work inbox shows no conversations.")
        attach("work")
    }
}
