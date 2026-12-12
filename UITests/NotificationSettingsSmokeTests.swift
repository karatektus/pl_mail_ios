import XCTest

/// The notification switches the server keeps (pl_mail#369): Settings →
/// Notifications shows the Inbox tabs from the server, and a switch flipped
/// here is written there. Needs the server's list to be
/// ["category:primary"], and leaves "Social" on.
final class NotificationSettingsSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the notification settings test.")

        try putBack()

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testTheServersSwitchesAreShownAndWritten() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")

        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()
        let page = app.buttons["Notifications"]
        XCTAssertTrue(page.waitForExistence(timeout: timeout), "No Notifications in Settings.")
        page.tap()

        let primary = app.switches["notify-category:primary"]
        XCTAssertTrue(
            primary.waitForExistence(timeout: timeout), "The server's switches are not shown.")
        XCTAssertEqual(primary.value as? String, "1", "Primary is not on, as the server has it.")

        let social = app.switches["notify-category:social"]
        XCTAssertEqual(social.value as? String, "0")
        social.switches.firstMatch.exists ? social.switches.firstMatch.tap() : social.tap()
        let deadline = Date.now.addingTimeInterval(10)
        while social.value as? String != "1", Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertEqual(social.value as? String, "1", "Social did not switch on.")
        Thread.sleep(forTimeInterval: 2)
        attach("switched")
    }

    override func tearDownWithError() throws {
        guard server != nil, token != nil else { return }
        try putBack()
    }

    /// Primary on and nothing else: what the test reads first.
    private func putBack() throws {
        try TestServer().call(
            "NotificationSettings/set",
            ["update": ["singleton": ["scopes": ["category:primary"]]]],
            using: ["urn:plmail:params:jmap:notifications"])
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
