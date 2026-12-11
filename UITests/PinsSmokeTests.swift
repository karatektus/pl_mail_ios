import XCTest

/// Pinning from the list against a real server (#4): long-press a row, Pin,
/// and the conversation is marked and sits at the top. Unpins again so the
/// server is left as it was found.
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/PinsSmokeTests …
final class PinsSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the pins test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testPinMovesARowToTheTopAndUnpinTakesItOff() throws {
        try signIn()

        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: timeout), "The list never appeared.")

        let rows = list.buttons
        XCTAssertTrue(
            rows.element(boundBy: 1).waitForExistence(timeout: timeout),
            "The pins test needs at least two conversations.")

        // The last row on screen, so that pinning visibly moves it.
        let target = rows.element(boundBy: min(rows.count, 4) - 1)
        let subject = target.label
        target.press(forDuration: 1.2)

        let pin = app.buttons["Pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "Pin is missing from the row menu.")
        pin.tap()

        let top = rows.element(boundBy: 0)
        XCTAssertTrue(
            waitUntil { top.label.contains("Pinned") }, "No row was marked pinned: \(top.label)")
        XCTAssertTrue(
            top.label.contains(String(subject.prefix(12))),
            "The pinned conversation is not the top row: \(top.label)")

        attach("pinned")

        top.press(forDuration: 1.2)
        let unpin = app.buttons["Unpin"]
        XCTAssertTrue(unpin.waitForExistence(timeout: 5), "Unpin is missing from the row menu.")
        unpin.tap()

        XCTAssertTrue(
            waitUntil { rows.element(boundBy: 0).label.contains("Pinned") == false },
            "Unpin left the row pinned.")
    }

    /// Polls the screen, never sleeps a fixed time.
    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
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
