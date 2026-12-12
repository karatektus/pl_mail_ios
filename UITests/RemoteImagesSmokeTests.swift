import XCTest

/// Whose remote images load, kept with the web (pl_mail#934): a domain the
/// server trusts is listed in Settings → Remote images, and blocking it
/// there takes it off the server.
///
/// Puts `*@newsletter.test` in the user's TrustedImageSender list first.
final class RemoteImagesSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the remote images test.")

        // The entry this test lists and then blocks, put there each run.
        try TestServer().call(
            "TrustedImageSender/set", ["create": ["n": ["address": "*@newsletter.test"]]],
            using: ["urn:plmail:params:jmap:remoteimages"])

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func testTheServersTrustedSendersAreListedAndCanBeBlocked() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")

        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()
        let page = app.buttons["Remote images"]
        XCTAssertTrue(page.waitForExistence(timeout: timeout), "No Remote images in Settings.")
        page.tap()

        let entry = app.staticTexts["*@newsletter.test"]
        XCTAssertTrue(entry.waitForExistence(timeout: timeout), "The server's entry is not listed.")
        attach("listed")

        entry.swipeLeft()
        app.buttons["Block"].tap()
        XCTAssertTrue(
            entry.waitForNonExistence(timeout: timeout), "The entry is still listed after Block.")
        attach("blocked")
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
