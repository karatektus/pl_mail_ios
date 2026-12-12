import XCTest

/// Settings built from the server's catalogue (pl_mail#1030): a switch set on
/// the phone is what the server holds, a value the server refuses comes back
/// under its row in the server's words, and search finds a setting by its
/// text. Puts everything back afterwards.
final class CatalogueSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the catalogue test.")
        try putBack()

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    override func tearDownWithError() throws {
        guard server != nil, token != nil else { return }
        try putBack()
    }

    func testASwitchReachesTheServerAndARefusalShowsUnderItsRow() throws {
        try openSettings()

        try open(area: "inbox", page: "disposal")
        let deleteNow = app.switches["catalogue-deleteNowButtons"]
        XCTAssertTrue(deleteNow.waitForExistence(timeout: timeout), "No Delete now switch.")
        deleteNow.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(
            waitFor { self.preference("deleteNowButtons") as? Bool == true },
            "The switch never reached the server.")
        attach("switch")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        try open(area: "reading_writing", page: "reading")
        let seconds = app.textFields["catalogue-markReadAfter"]
        for _ in 0..<4 where seconds.isHittable == false { app.swipeUp() }
        XCTAssertTrue(seconds.waitForExistence(timeout: timeout), "No mark-read field.")
        seconds.tap()
        seconds.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) {
            app.menuItems["Select All"].tap()
        }
        seconds.typeText("999\n")
        let refusal = app.staticTexts["catalogue-refusal-markReadAfter"]
        XCTAssertTrue(refusal.waitForExistence(timeout: timeout), "The refusal is not shown.")
        XCTAssertTrue(refusal.label.contains("300"), "Not the server's sentence: \(refusal.label)")
        XCTAssertEqual(preference("markReadAfter") as? Int, 0, "A refused value was stored.")
        attach("refusal")
    }

    func testSearchFindsASettingByItsText() throws {
        try openSettings()
        let search = app.searchFields["Search settings"]
        XCTAssertTrue(search.waitForExistence(timeout: timeout), "No search field.")
        search.tap()
        search.typeText("Delete now")
        XCTAssertTrue(
            app.switches["catalogue-deleteNowButtons"].waitForExistence(timeout: timeout),
            "Search did not find the setting.")
        attach("search")
    }

    private func openSettings() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()
    }

    private func open(area: String, page: String) throws {
        let areaRow = app.buttons["catalogue-area-\(area)"]
        XCTAssertTrue(areaRow.waitForExistence(timeout: timeout), "No area \(area).")
        for _ in 0..<4 where areaRow.isHittable == false { app.swipeUp() }
        areaRow.tap()
        let pageRow = app.buttons["catalogue-page-\(page)"]
        XCTAssertTrue(pageRow.waitForExistence(timeout: timeout), "No page \(page).")
        pageRow.tap()
    }

    private func preference(_ name: String) -> Any? {
        let answer = try? TestServer().call(
            "Preferences/get", ["ids": NSNull()], using: ["urn:plmail:params:jmap:preferences"])
        return ((answer?["list"] as? [[String: Any]])?.first)?[name]
    }

    private func putBack() throws {
        try TestServer().preferences(["deleteNowButtons": false, "markReadAfter": 0])
    }

    private func waitFor(_ check: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(15)
        while Date.now < deadline {
            if check() { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return false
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
