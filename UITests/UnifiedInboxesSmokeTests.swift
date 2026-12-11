import XCTest

/// Several unified inboxes against a real server (pl_mail#265, #2): each is a
/// sidebar row in the web's order, the app stands on the first, and another
/// opens its own list under its own name.
///
/// Needs a server user with two inboxes, the second named "Work".
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/UnifiedInboxesSmokeTests …
final class UnifiedInboxesSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the unified inboxes test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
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

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func signIn() throws {
        let address = app.textFields.element(boundBy: 0)
        XCTAssertTrue(address.waitForExistence(timeout: timeout), "Onboarding never appeared.")
        address.tap()
        address.typeText(try XCTUnwrap(server))

        let secret = app.secureTextFields.element(boundBy: 0)
        let field = secret.exists ? secret : app.textFields.element(boundBy: 1)
        field.tap()
        field.typeText(try XCTUnwrap(token))

        app.buttons["Connect"].tap()

        let use = app.buttons["Use this server"]
        XCTAssertTrue(use.waitForExistence(timeout: timeout), "The server was never verified.")
        use.tap()
    }
}
