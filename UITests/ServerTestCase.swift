import XCTest

/// What every test against a real server starts with: a clean app, in
/// English, and the way in. Skips without a server, so a plain
/// `xcodebuild test` stays green offline.
class ServerTestCase: XCTestCase {
    var app: XCUIApplication!
    let timeout: TimeInterval = 30

    /// Puts the server in the state the test needs, before the app starts.
    func prepareServer(_ api: TestServer) throws {}

    override func setUpWithError() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipIf(
            environment["PLMAIL_TEST_SERVER"] == nil || environment["PLMAIL_TEST_TOKEN"] == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run this test.")
        try prepareServer(TestServer())

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func signIn() throws {
        let api = try TestServer()
        let address = app.textFields.element(boundBy: 0)
        XCTAssertTrue(address.waitForExistence(timeout: timeout), "Onboarding never appeared.")
        address.tap()
        address.typeText(api.server)

        let secret = app.secureTextFields.element(boundBy: 0)
        let field = secret.exists ? secret : app.textFields.element(boundBy: 1)
        field.tap()
        field.typeText(api.token)

        app.buttons["Connect"].tap()

        let use = app.buttons["Use this server"]
        XCTAssertTrue(use.waitForExistence(timeout: timeout), "The server was never verified.")
        use.tap()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The conversation list never appeared.")
    }

    /// The list's row whose spoken label holds `text`.
    func row(_ text: String) -> XCUIElement {
        app.collectionViews.firstMatch.buttons
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The same, scrolled to: a list only builds the rows near the screen, so
    /// one further down does not exist until it is.
    @discardableResult
    func scrollToRow(_ text: String) -> XCUIElement {
        let wanted = row(text)
        if wanted.waitForExistence(timeout: 5) == false || wanted.isHittable == false {
            for _ in 0..<8 where (wanted.exists && wanted.isHittable) == false {
                app.collectionViews.firstMatch.swipeUp(velocity: .slow)
            }
        }
        XCTAssertTrue(wanted.waitForExistence(timeout: timeout), "No row “\(text)”.")
        return wanted
    }

    /// Settings, from the list signing in ends at, and in them one page.
    func openSettings(area: String, page: String) {
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()
        let areaRow = app.buttons["catalogue-area-\(area)"]
        XCTAssertTrue(areaRow.waitForExistence(timeout: timeout), "No area \(area).")
        for _ in 0..<4 where areaRow.isHittable == false { app.swipeUp() }
        areaRow.tap()
        let pageRow = app.buttons["catalogue-page-\(page)"]
        XCTAssertTrue(pageRow.waitForExistence(timeout: timeout), "No page \(page).")
        pageRow.tap()
    }

    /// Opens the keys on this phone, and leaves Settings again.
    func unlockKeys(with password: String) {
        openSettings(area: "account", page: "encryption")
        app.buttons["End-to-end encryption"].firstMatch.tap()
        let unlockKeys = app.buttons["Unlock keys…"]
        XCTAssertTrue(
            unlockKeys.waitForExistence(timeout: timeout), "The keys do not show as locked.")
        unlockKeys.tap()
        let secret = app.secureTextFields["unlock-secret"]
        XCTAssertTrue(secret.waitForExistence(timeout: timeout), "No password field.")
        secret.typeText(password + "\n")
        XCTAssertTrue(
            app.staticTexts["Unlocked"].waitForExistence(timeout: timeout),
            "The keys did not open.")
        attach("settings-unlocked")
        for _ in 0..<3 { app.navigationBars.buttons.element(boundBy: 0).tap() }
        app.buttons["Done"].firstMatch.tap()
        // Settings was opened from the sidebar; its first row is the inbox.
        app.cells.firstMatch.tap()
    }

    func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

extension XCTestCase {
    /// The composer's address-book suggestions ask for Contacts once; the
    /// system sheet would sit over everything this test taps.
    func allowContactsIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let share = springboard.buttons.matching(
            NSPredicate(
                format:
                    "label BEGINSWITH 'Share All' OR label BEGINSWITH 'Alle' OR label == 'Allow'")
        ).firstMatch
        if share.waitForExistence(timeout: 2) { share.tap() }
    }
}

extension XCUIElement {
    /// Taps once the element has stopped moving. Typing makes the simulator
    /// drop the keyboard for about a second, and an alert or a bar above it
    /// slides down and up again: a tap in between lands where it no longer is,
    /// and nothing says so.
    func tapWhenStill(timeout: TimeInterval = 10) {
        let deadline = Date.now.addingTimeInterval(timeout)
        var last = CGRect.null
        var stillSince = Date.now
        while Date.now < deadline {
            let now = exists ? frame : .null
            if now != last {
                last = now
                stillSince = .now
            } else if now.isNull == false, Date.now.timeIntervalSince(stillSince) > 1.5 {
                break
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        tap()
    }
}
