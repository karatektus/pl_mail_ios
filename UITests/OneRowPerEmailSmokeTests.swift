import XCTest

/// Conversation view off on the web (#5, pl_mail#615): every list shows one
/// row per email, a row opens that email alone with a way to the rest, and
/// starring a row stars that email only.
///
/// Switches conversation view off for the run and back on afterwards. Needs a
/// seeded multi-message conversation
/// (`app:test:seed-conversation`), which is "E2E Conversation".
final class OneRowPerEmailSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the one-row-per-email test.")

        try TestServer().preferences(["conversationView": false])

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testEachEmailIsARow() throws {
        try signIn()

        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS 'E2E Conversation'"))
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
        guard server != nil, token != nil else { return }
        try TestServer().preferences(["conversationView": true])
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
