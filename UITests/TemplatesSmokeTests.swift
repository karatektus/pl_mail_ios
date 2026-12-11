import XCTest

/// Templates against a real server (Android #116): one is inserted from the
/// composer, rendered by the server, and its open "First name" marker fills
/// in once To has a name; Settings lists them and writes a new one.
///
/// Needs a template named "Follow-up" on the seeded account, subject
/// "Quick follow-up, {{recipient.first_name}}", body
/// "<p>Hi {{recipient.first_name}},</p><p>just checking in about last week.</p>".
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/TemplatesSmokeTests …
final class TemplatesSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the templates test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testATemplateIsInsertedAndFilledForTheRecipient() throws {
        try signIn()

        let compose = app.buttons["New message"]
        if compose.waitForExistence(timeout: 5) == false, app.cells.firstMatch.exists {
            app.cells.element(boundBy: 0).tap()
        }
        XCTAssertTrue(compose.waitForExistence(timeout: timeout), "No compose button.")
        compose.tap()

        let body = app.textViews.element(boundBy: 0)
        XCTAssertTrue(body.waitForExistence(timeout: timeout), "The composer never opened.")
        body.tap()
        allowContactsIfAsked()

        app.buttons["Attach"].firstMatch.tap()
        let menuItem = app.buttons["Template"].firstMatch
        XCTAssertTrue(
            menuItem.waitForExistence(timeout: timeout), "No Template entry under Attach.")
        menuItem.tap()

        let template = app.buttons["template-Follow-up"]
        XCTAssertTrue(template.waitForExistence(timeout: timeout), "The template is not listed.")
        attach("picker")
        template.tap()

        XCTAssertTrue(
            waitUntil { (body.value as? String)?.contains("Hi First name,") == true },
            "The rendered template is not in the body: \(String(describing: body.value))")
        let subject = app.textFields["Subject"]
        XCTAssertEqual(subject.value as? String, "Quick follow-up, {{recipient.first_name}}")
        attach("inserted-open")

        let to = app.textFields.element(boundBy: 0)
        to.tap()
        to.typeText("Dana Whitfield <dana@example.org>,")

        XCTAssertTrue(
            waitUntil { (body.value as? String)?.contains("Hi Dana,") == true },
            "The open marker was not filled: \(String(describing: body.value))")
        XCTAssertEqual(subject.value as? String, "Quick follow-up, Dana")
        attach("filled")
        XCTAssertEqual(
            app.buttons.matching(identifier: "Remove recipient").count, 1,
            "The recipient was committed more than once.")
        XCTAssertNotEqual(
            to.value as? String, "Dana Whitfield <dana@example.org>,",
            "The field kept the committed text.")
    }

    func testSettingsListsTemplatesAndWritesANewOne() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")

        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()
        let templates = app.buttons["Templates"]
        XCTAssertTrue(templates.waitForExistence(timeout: timeout), "No Templates in Settings.")
        templates.tap()

        XCTAssertTrue(
            app.staticTexts["Follow-up"].waitForExistence(timeout: timeout),
            "The template is not listed.")

        let name = "Thanks \(Int(Date.now.timeIntervalSince1970) % 100_000)"
        app.buttons["template-new"].tap()
        let field = app.textFields["template-name"]
        XCTAssertTrue(field.waitForExistence(timeout: timeout), "The editor did not open.")
        field.tap()
        field.typeText(name)
        let editor = app.textViews["template-body"]
        editor.tap()
        editor.typeText("Thank you, ")
        app.buttons["template-variables-keyboard"].firstMatch.tap()
        let variable = app.buttons["Recipient's first name"].firstMatch
        if variable.waitForExistence(timeout: 5) == false { attach("menu") }
        XCTAssertTrue(
            variable.exists, "The variables are not offered. Tree:\n\(app.debugDescription)")
        variable.tap()
        XCTAssertTrue(
            waitUntil { (editor.value as? String)?.contains("{{recipient.first_name}}") == true },
            "The variable did not go in at the caret: \(String(describing: editor.value))")
        attach("editor")
        app.buttons["template-save"].tap()

        XCTAssertTrue(
            app.staticTexts[name].waitForExistence(timeout: timeout),
            "The new template is not listed.")
        attach("saved")
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if condition() { return true }
            _ = app.wait(for: .runningForeground, timeout: 0.5)
            Thread.sleep(forTimeInterval: 0.5)
        }
        return condition()
    }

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
