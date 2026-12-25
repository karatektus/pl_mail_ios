import XCTest

/// Labels by account against a real server (pl_mail#690, #6): with the
/// setting on, the merged LABELS list goes, the label sits under its account,
/// and renaming it there renames it on that account. Renames it back.
///
/// Needs a label named "E2E Label"; switches Labels by account on for the
/// run and off afterwards.
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/LabelsByAccountSmokeTests …
final class LabelsByAccountSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the labels by account test.")

        try TestServer().preferences(["labelsByAccount": true])

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testLabelSitsUnderItsAccountAndRenamesThere() throws {
        try signIn()

        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }

        let accounts = app.staticTexts["ACCOUNTS"]
        XCTAssertTrue(accounts.waitForExistence(timeout: timeout), "No accounts section.")
        XCTAssertFalse(app.staticTexts["LABELS"].exists, "The merged label list is still drawn.")

        // The accounts sit below the groupware rows.
        app.swipeUp()
        let account = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'E2E Mailbox' OR label == 'mailbox@e2e.test'")
        )
        .firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: timeout), "No E2E Mailbox account row.")
        account.tap()
        app.swipeUp()

        let label = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'E2E Label'"))
            .firstMatch
        XCTAssertTrue(
            label.waitForExistence(timeout: timeout), "The label is not under its account.")
        attach("under-account")

        try rename(label, to: "E2E Renamed")
        let renamed = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'E2E Renamed'")
        )
        .firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: timeout), "The rename never showed.")
        attach("renamed")

        try rename(renamed, to: "E2E Label")
        XCTAssertTrue(label.waitForExistence(timeout: timeout), "Renaming back failed.")
    }

    private func rename(_ row: XCUIElement, to name: String) throws {
        row.press(forDuration: 1.2)
        let item = app.buttons["Rename for this account…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No per-account rename in the menu.")
        item.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No rename field.")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + name)
        app.alerts.buttons["Rename"].tapWhenStill()
    }

    override func tearDownWithError() throws {
        guard server != nil, token != nil else { return }
        try TestServer().preferences(["labelsByAccount": false])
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
