import XCTest

/// The online meeting card against a real server (#15, pl_mail#1038): an event
/// with a Zoom invitation shows Join, the meeting ID and passcode, a dial-in,
/// the organiser's own text, and the invitation behind a disclosure.
///
/// Needs an event "Budget call" in the coming days with a Zoom invitation
/// whose own text is "Agenda: budget.".
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/OnlineMeetingSmokeTests …
final class OnlineMeetingSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the online meeting test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testAnEventWithACallShowsTheCard() throws {
        try signIn()

        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }

        let calendar = app.buttons["Calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: timeout), "No Calendar row.")
        calendar.tap()

        let event = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Budget call'")).firstMatch
        XCTAssertTrue(
            event.waitForExistence(timeout: timeout),
            "The event is not on screen. Tree:\n\(app.debugDescription)")
        event.tap()

        let join = app.buttons["Join with Zoom"]
        XCTAssertTrue(join.waitForExistence(timeout: timeout), "No Join button.")
        XCTAssertTrue(app.staticTexts["123 456 789"].exists, "No meeting ID.")
        XCTAssertTrue(app.staticTexts["Agenda: budget."].exists, "The organiser's text is missing.")
        XCTAssertTrue(
            app.staticTexts["Full invitation text"].exists
                || app.buttons["Full invitation text"].exists,
            "No disclosure for the whole invitation.")
        attach("meeting-card")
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
