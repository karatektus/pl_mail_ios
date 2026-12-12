import XCTest

/// Contacts against a real server (Android #117): the sidebar opens the
/// user's address books, a new contact is written there, opens on its own
/// page, and is deleted again.
///
/// Needs "Grace Hopper" among the seeded user's contacts (account `local`).
final class ContactsSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the contacts test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testAContactIsListedWrittenOpenedAndDeleted() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")

        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        let row = app.buttons["Contacts"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "No Contacts in the sidebar.")
        row.tap()

        XCTAssertTrue(
            app.staticTexts["Grace Hopper"].waitForExistence(timeout: timeout),
            "The seeded contact is not listed.")
        attach("list")

        app.buttons["contacts-new"].tap()
        let given = app.textFields["contact-given"]
        XCTAssertTrue(given.waitForExistence(timeout: timeout), "The editor did not open.")
        given.tap()
        given.typeText("Ada")
        app.textFields["contact-surname"].tap()
        app.textFields["contact-surname"].typeText("Lovelace")
        app.buttons["contact-add-email"].tap()
        let email = app.textFields["contact-email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("ada@engine.test")
        attach("editor")
        app.buttons["contact-save"].tap()

        let created = app.staticTexts["Ada Lovelace"]
        XCTAssertTrue(created.waitForExistence(timeout: timeout), "The new contact is not listed.")
        created.tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'ada@engine.test'")).firstMatch
                .waitForExistence(timeout: timeout),
            "The contact's page does not show the address.")
        attach("detail")

        app.buttons["Delete contact"].firstMatch.tap()
        let confirm = app.buttons.matching(identifier: "Delete contact").element(boundBy: 1)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "No confirmation.")
        confirm.tap()
        XCTAssertTrue(
            created.waitForNonExistence(timeout: timeout), "The deleted contact is still listed.")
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
