import XCTest

/// Tasks against a real server (#10): the sidebar row opens My Day with a
/// task due today, a new task added there lands on the server and can be
/// ticked off, and a row opens the editor with its steps. Deletes the task it
/// made.
///
/// Needs a task due today titled "Seed task" with a step.
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/TasksSmokeTests …
final class TasksSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the tasks test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testMyDayAddTickAndEdit() throws {
        try signIn()

        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }

        let row = app.buttons["Tasks"]
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "No Tasks row in the sidebar.")
        row.tap()

        let seed = app.staticTexts["Seed task"]
        XCTAssertTrue(
            seed.waitForExistence(timeout: timeout), "My Day does not show the seeded task.")
        attach("my-day")

        let field = app.textFields["Add a task for today"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No add field.")
        field.tap()
        field.typeText("UI test task\n")
        let added = app.staticTexts["UI test task"]
        XCTAssertTrue(added.waitForExistence(timeout: timeout), "The new task never showed.")

        // The new task's own tick: the row reads its title after the button.
        let ticks = app.buttons.matching(identifier: "Mark as done")
        XCTAssertTrue(ticks.firstMatch.waitForExistence(timeout: 5), "No tick on the open tasks.")
        ticks.firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts["Completed"].waitForExistence(timeout: timeout),
            "Ticking a task did not move it to Completed.")
        attach("ticked")

        seed.tap()
        XCTAssertTrue(
            app.staticTexts["First step"].waitForExistence(timeout: timeout),
            "The editor does not show the step.")
        attach("editor")
        app.buttons["Cancel"].tap()

        // Clean up: the test's own task.
        let mine = app.staticTexts["UI test task"]
        if mine.waitForExistence(timeout: 5) {
            mine.swipeLeft()
            let delete = app.buttons["Delete"]
            if delete.waitForExistence(timeout: 3) { delete.tap() }
        }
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
