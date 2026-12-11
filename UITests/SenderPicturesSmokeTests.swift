import XCTest

/// Sender pictures against a real server (Android #118): a message from
/// another plMail user with a profile picture shows it in the list and the
/// reader instead of initials.
///
/// Needs a message from support@plmail.test, subject "Lunch on Friday?",
/// whose account's user has a profile picture. The avatar is hidden from
/// accessibility, so the screenshots are the check.
final class SenderPicturesSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the sender pictures test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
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
