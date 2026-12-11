import XCTest

/// End-to-end encrypted mail against a real server (#7 groundwork,
/// pl_mail#28): a message the web encrypted lists as "Encrypted message",
/// asks for the keys, and once the plMail password unlocks them opens with
/// its protected subject, its body and a verified signature.
///
/// Needs the seeded user's keyring (sign in once on the web) and a message
/// made with Packages/PLMail/Tools/pgp-vectors/make-mail.mjs (`--files`),
/// subject "Secret plans", imported into the inbox. The seeded user's password is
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
        XCTAssertTrue(
            app.webViews.images["dot"].waitForExistence(timeout: timeout),
            "The inline image inside the encrypted message is not shown.")
        attach("opened")

        let file = app.buttons.matching(NSPredicate(format: "label CONTAINS 'plan.pdf'")).firstMatch
        XCTAssertTrue(
            file.waitForExistence(timeout: timeout), "The encrypted attachment is not listed.")
        file.tap()
        XCTAssertTrue(
            app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS 'plan'"))
                .firstMatch
                .waitForExistence(timeout: timeout)
                || app.staticTexts["plan.pdf"].waitForExistence(timeout: 5),
            "The attachment did not open in Quick Look. Tree:\n\(app.debugDescription)")
        attach("attachment-preview")
    }

    func testAnEncryptedMessageIsSealedAndSent() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")

        // The keys first, from Settings, as someone would before writing.
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()
        let encryption = app.buttons["End-to-end encryption"]
        XCTAssertTrue(
            encryption.waitForExistence(timeout: timeout), "No encryption page in Settings.")
        encryption.tap()
        let unlockKeys = app.buttons["Unlock keys…"]
        XCTAssertTrue(
            unlockKeys.waitForExistence(timeout: timeout), "The keys do not show as locked.")
        unlockKeys.tap()
        let secret = app.secureTextFields["unlock-secret"]
        XCTAssertTrue(secret.waitForExistence(timeout: timeout), "No password field.")
        secret.typeText(password + "\n")
        XCTAssertTrue(
            app.staticTexts["mailbox@e2e.test"].waitForExistence(timeout: timeout),
            "The address key is not listed.")
        attach("settings-unlocked")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Done"].firstMatch.tap()

        let compose = app.buttons["New message"]
        if compose.waitForExistence(timeout: 5) == false, app.cells.firstMatch.exists {
            app.cells.element(boundBy: 0).tap()
        }
        XCTAssertTrue(compose.waitForExistence(timeout: timeout), "No compose button.")
        compose.tap()

        let to = app.textFields.element(boundBy: 0)
        XCTAssertTrue(to.waitForExistence(timeout: timeout), "The composer never opened.")
        to.tap()
        to.typeText("mailbox@e2e.test")
        let subject = app.textFields["Subject"]
        if subject.exists {
            subject.tap()
            subject.typeText("Sealed from iOS")
        }
        let body = app.textViews.element(boundBy: 0)
        body.tap()
        app.typeText("Encrypted on the phone.")

        allowContactsIfAsked()

        // The note under the recipients has scrolled away with the body;
        // the lock says the same.
        let lock = app.buttons["compose-encryption"]
        XCTAssertTrue(lock.waitForExistence(timeout: timeout), "No lock in the composer.")
        let deadline = Date.now.addingTimeInterval(timeout)
        while lock.label != "Encrypted", Date.now < deadline {
            _ = lock.waitForExistence(timeout: 1)
        }
        XCTAssertEqual(lock.label, "Encrypted", "Automatic did not choose encryption.")
        attach("compose-encrypted")

        // The lock switches it off and opens the panel; Auto brings it back.
        app.buttons["compose-encryption"].tap()
        let mode = app.segmentedControls["encryption-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: timeout), "The encryption panel did not open.")
        XCTAssertTrue(mode.buttons["Off"].isSelected, "The lock did not switch encryption off.")
        XCTAssertTrue(
            app.descendants(matching: .any)["encryption-row-mailbox@e2e.test"].exists,
            "No row for the recipient.")
        attach("panel")
        mode.buttons["Auto"].tap()
        app.buttons["Done"].firstMatch.tap()

        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The composer did not close on send.")
        attach("sent")
    }

    /// The composer's address-book suggestions ask for Contacts once; the
    /// system sheet would sit over everything this test taps.
    private func allowContactsIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let share = springboard.buttons.matching(
            NSPredicate(
                format:
                    "label BEGINSWITH 'Share All' OR label BEGINSWITH 'Alle' OR label == 'Allow'")
        ).firstMatch
        if share.waitForExistence(timeout: 2) { share.tap() }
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
