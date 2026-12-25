import XCTest

/// The fold of a long conversation (#11) and newest first (#13), against a
/// real server holding a conversation of five or more messages whose subject
/// contains `PLMAIL_TEST_LONG_SUBJECT`, or without one a conversation of its own.
final class ReaderFoldSmokeTests: XCTestCase {
    private let timeout: TimeInterval = 30
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    func testOldestFirstFoldsTheMiddleAndOpens() throws {
        let app = try launch(newestFirst: false)
        try openLongConversation(app)

        let fold = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "earlier messages")
        ).firstMatch
        XCTAssertTrue(fold.waitForExistence(timeout: timeout), "No fold in a long conversation.")
        attach(app, "fold-oldest-first")

        fold.tap()
        XCTAssertTrue(waitUntil { fold.exists == false }, "Opening the fold left it in place.")
        attach(app, "fold-opened")
    }

    func testNewestFirstStillFolds() throws {
        let app = try launch(newestFirst: true)
        try openLongConversation(app)

        let fold = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "earlier messages")
        ).firstMatch
        XCTAssertTrue(fold.waitForExistence(timeout: timeout), "No fold with newest first.")
        attach(app, "fold-newest-first")
    }

    // MARK: - Steps

    private func launch(newestFirst: Bool) throws -> XCUIApplication {
        try XCTSkipIf(
            env["PLMAIL_TEST_SERVER"] == nil || env["PLMAIL_TEST_TOKEN"] == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the reader test.")
        if env["PLMAIL_TEST_LONG_SUBJECT"] == nil {
            try TestServer().deliverConversation("Six messages long", messages: 6)
        }
        let app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launchArguments += ["-plmail.reading.newestFirst", newestFirst ? "YES" : "NO"]
        app.launch()
        try signIn(app)
        return app
    }

    private func openLongConversation(_ app: XCUIApplication) throws {
        let subject = env["PLMAIL_TEST_LONG_SUBJECT"] ?? "Six messages long"
        let row = app.collectionViews.firstMatch.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", subject)
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "No conversation called \(subject).")
        row.tap()
        XCTAssertTrue(
            app.buttons["Reply"].waitForExistence(timeout: timeout), "The reader never opened.")
    }

    private func signIn(_ app: XCUIApplication) throws {
        let address = app.textFields.element(boundBy: 0)
        XCTAssertTrue(address.waitForExistence(timeout: timeout), "Onboarding never appeared.")
        address.tap()
        address.typeText(try XCTUnwrap(env["PLMAIL_TEST_SERVER"]))
        let secret = app.secureTextFields.element(boundBy: 0)
        let field = secret.exists ? secret : app.textFields.element(boundBy: 1)
        field.tap()
        field.typeText(try XCTUnwrap(env["PLMAIL_TEST_TOKEN"]))
        app.buttons["Connect"].tap()
        let use = app.buttons["Use this server"]
        XCTAssertTrue(use.waitForExistence(timeout: timeout), "The server was never verified.")
        use.tap()
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
