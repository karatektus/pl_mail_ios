import XCTest

/// Signing in through the server's own login page, as a person does it.
///
/// Needs an account that signs in with `PLMAIL_TEST_PASSWORD`, and in it an
/// OpenPGP key and a sealed message called "Secret", to see the keys arrive.
final class BrowserSignInSmokeTests: ServerTestCase {
    private func openBrowser(at server: String) {
        let address = app.textFields.element(boundBy: 0)
        XCTAssertTrue(address.waitForExistence(timeout: timeout), "Onboarding never appeared.")
        address.tap()
        address.typeText(server)
        app.buttons["browser-sign-in"].tap()

        // The system asks before it shares the browser's cookies with an app,
        // in its own language: the second button goes on.
        let go = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .alerts.buttons.element(boundBy: 1)
        XCTAssertTrue(go.waitForExistence(timeout: timeout), "The browser was never offered.")
        go.tap()
    }

    private func dismissPasswordOffer() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Not Now", "Später"] {
            for button in [app.buttons[label], springboard.buttons[label]]
            where button.waitForExistence(timeout: 3) {
                button.tap()
                return
            }
        }
    }

    func testClosingTheBrowserReturnsToTheForm() throws {
        openBrowser(at: try TestServer().server)
        let cancel = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Cancel", "Abbrechen", "Close", "Schließen"])
        ).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: timeout), "The browser never opened.")
        attach("browser-open")
        cancel.tap()

        let again = app.buttons["browser-sign-in"]
        XCTAssertTrue(again.waitForExistence(timeout: timeout))
        XCTAssertTrue(again.isEnabled)
        XCTAssertFalse(app.staticTexts["Couldn't connect"].exists, "Cancelling is no failure.")
    }

    func testSigningInBringsTheMailboxAndItsKeys() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let password = environment["PLMAIL_TEST_PASSWORD"], password.isEmpty == false else {
            throw XCTSkip("Set PLMAIL_TEST_PASSWORD to an account that signs in with it.")
        }
        openBrowser(at: try TestServer().server)

        let email = app.webViews.textFields.firstMatch
        if email.waitForExistence(timeout: 15) {
            email.tap()
            email.typeText(password)
            // The keyboard covers the next field until it is put away.
            app.webViews.staticTexts["Sign in to your account"].firstMatch.tap()
            let secret = app.webViews.secureTextFields.firstMatch
            secret.tap()
            secret.typeText(password + "\n")
            // The system offers to keep the password, over the page.
            dismissPasswordOffer()
        }
        let connect = app.webViews.buttons["Connect"].firstMatch
        let appeared = connect.waitForExistence(timeout: timeout)
        attach("browser-question")
        XCTAssertTrue(appeared, "The server never asked about this device.")
        connect.tap()
        // Signed in from an earlier run, the page asks for the password once
        // more to pack the keys.
        let unlock = app.webViews.buttons["Unlock"].firstMatch
        if unlock.waitForExistence(timeout: 5) {
            let secret = app.webViews.secureTextFields.firstMatch
            secret.tap()
            secret.typeText(password + "\n")
            dismissPasswordOffer()
        }

        let use = app.buttons["Use this server"]
        XCTAssertTrue(use.waitForExistence(timeout: timeout), "The app never got the code.")
        attach("browser-back")
        use.tap()

        // Opens without the password: the keys came with the sign-in.
        let sealed = scrollToRow("Secret")
        sealed.tap()
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", "End-to-end encrypted")
            ).firstMatch.waitForExistence(timeout: timeout), "The keys did not arrive.")
        attach("browser-keys")
    }
}
