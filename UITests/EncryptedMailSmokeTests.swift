import XCTest

/// End-to-end encrypted mail against a real server (#7 groundwork,
/// pl_mail#28): a message the web encrypted lists as "Encrypted message",
/// asks for the keys, and once the plMail password unlocks them opens with
/// its protected subject, its body and a verified signature.
///
/// Needs the seeded user's keyring (sign in once on the web) and a message
/// made with Packages/PLMail/Tools/pgp-vectors/make-mail.mjs, subject
/// "Secret plans", imported into the inbox. The seeded user's password is
/// its address, which `PLMAIL_TEST_PASSWORD` overrides.
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/EncryptedMailSmokeTests …
final class EncryptedMailSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }
    private var password: String {
        ProcessInfo.processInfo.environment["PLMAIL_TEST_PASSWORD"] ?? "e2e@plmail.test"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the encrypted mail test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testAnEncryptedMessageOpensOnceTheKeysAreUnlocked() throws {
        try signIn()

        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Encrypted message'")).firstMatch
        XCTAssertTrue(
            row.waitForExistence(timeout: timeout),
            "No encrypted row. Tree:\n\(app.debugDescription)")
        attach("list")
        row.tap()

        let unlock = app.buttons["Unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: timeout), "No Unlock on the notice.")
        attach("locked")
        unlock.tap()

        let secret = app.secureTextFields["unlock-secret"]
        XCTAssertTrue(secret.waitForExistence(timeout: timeout), "No password field.")
        secret.typeText("not the password\n")
        XCTAssertTrue(
            app.staticTexts["That doesn't open your keys. Try again."].waitForExistence(
                timeout: timeout),
            "A wrong password was not refused.")
        // A wrong secret is cleared, and the field keeps the focus.
        secret.typeText(password + "\n")

        let verified = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Signature verified'")).firstMatch
        XCTAssertTrue(
            verified.waitForExistence(timeout: timeout),
            "The message did not open as verified. Tree:\n\(app.debugDescription)")
        XCTAssertTrue(
            app.staticTexts["Secret plans"].waitForExistence(timeout: timeout),
            "The protected subject is not shown.")
        XCTAssertTrue(
            app.webViews.staticTexts["Only the two of us can read this."].waitForExistence(
                timeout: timeout),
            "The decrypted body is not shown.")
        attach("opened")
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
