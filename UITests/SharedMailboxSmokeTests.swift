import XCTest

/// A mailbox shared read-only with the user, against a real server (#14,
/// pl_mail#598): it has a section of its own, its mail stays out of the user's
/// Inbox, its own Inbox lists it, and archiving there is refused with the
/// reason before anything moves.
///
/// Needs `app:test:seed-shared-mailbox --email=<owner> --member=<user>:read`.
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/SharedMailboxSmokeTests …
final class SharedMailboxSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the shared mailbox test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testASharedMailboxIsItsOwnAndReadOnly() throws {
        try signIn()

        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: timeout), "The list never appeared.")
        XCTAssertTrue(
            list.buttons.element(boundBy: 0).waitForExistence(timeout: timeout),
            "The Inbox is empty.")
        XCTAssertFalse(
            app.staticTexts["Order 4411 never arrived"].exists,
            "The shared mailbox's mail is in the user's own Inbox.")

        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }

        XCTAssertTrue(
            app.staticTexts["SHARED MAILBOXES"].waitForExistence(timeout: timeout),
            "No Shared mailboxes section.")
        let support = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Support'"))
            .firstMatch
        XCTAssertTrue(support.waitForExistence(timeout: timeout), "No Support mailbox row.")
        attach("sidebar")
        support.tap()

        let inboxes = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Inbox'"))
        let supportInbox = inboxes.element(boundBy: inboxes.count - 1)
        XCTAssertTrue(supportInbox.waitForExistence(timeout: timeout), "No Inbox under Support.")
        supportInbox.tap()

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Order 4411'"))
            .firstMatch
        XCTAssertTrue(
            row.waitForExistence(timeout: timeout), "Support's Inbox does not list its mail.")
        row.press(forDuration: 1.2)
        let archive = app.buttons["Archive"]
        XCTAssertTrue(archive.waitForExistence(timeout: 5), "No Archive in the row menu.")
        archive.tap()

        XCTAssertTrue(
            app.staticTexts["You can only read this shared mailbox."].waitForExistence(timeout: 10),
            "Archiving in a read-only mailbox was not refused with the reason.")
        XCTAssertTrue(row.exists, "The row was moved although the archive was refused.")
        attach("refused")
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
