import XCTest

/// Settings kept on the server (pl_mail#1119): Profile and Reading write
/// through Preferences/set, and the server then holds the new values. Puts
/// them back afterwards.
final class PreferencesSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the preferences test.")
        try write(["jobTitle": NSNull(), "markReadAfter": 0])

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    override func tearDownWithError() throws {
        try write(["jobTitle": NSNull(), "markReadAfter": 0])
    }

    func testProfileAndReadingAreWrittenToTheServer() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()

        let profile = app.buttons["settings-profile"]
        if profile.waitForExistence(timeout: timeout) == false { app.swipeUp() }
        XCTAssertTrue(profile.waitForExistence(timeout: timeout), "No Profile in Settings.")
        profile.tap()

        let first = app.textFields["profile-first-name"]
        XCTAssertTrue(first.waitForExistence(timeout: timeout), "The profile never opened.")
        let deadline = Date.now.addingTimeInterval(10)
        while first.value as? String != "E2E", Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertEqual(first.value as? String, "E2E", "The server's first name is not shown.")

        let title = app.textFields["Job title"]
        title.tap()
        title.typeText("Pilot")
        app.buttons["profile-save"].tap()
        attach("profile")
        XCTAssertTrue(
            waitForServer { $0["jobTitle"] as? String == "Pilot" },
            "The job title never reached the server.")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["settings-reading"].tap()
        let markRead = app.buttons["prefs-mark-read"]
        XCTAssertTrue(
            markRead.waitForExistence(timeout: timeout), "Reading and lists never opened.")
        markRead.tap()
        let never = app.buttons["Never"].firstMatch
        XCTAssertTrue(never.waitForExistence(timeout: 5), "No Never among the delays.")
        never.tap()
        attach("reading")
        XCTAssertTrue(
            waitForServer { $0["markReadAfter"] is NSNull },
            "Mark as read: never did not reach the server.")
    }

    // MARK: - The server, directly

    private func call(_ method: String, _ arguments: [String: Any]) throws -> [String: Any] {
        var request = URLRequest(
            url: try XCTUnwrap(URL(string: "\(try XCTUnwrap(server))/jmap/api")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(try XCTUnwrap(token))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "using": ["urn:ietf:params:jmap:core", "urn:plmail:params:jmap:preferences"],
            "methodCalls": [[method, arguments, "c"]],
        ])
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var body: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            body = data
            done.signal()
        }.resume()
        done.wait()
        let json = try JSONSerialization.jsonObject(with: try XCTUnwrap(body)) as? [String: Any]
        let responses = try XCTUnwrap(json?["methodResponses"] as? [[Any]])
        return try XCTUnwrap(responses.first?[1] as? [String: Any])
    }

    private func write(_ patch: [String: Any]) throws {
        _ = try call("Preferences/set", ["update": ["singleton": patch]])
    }

    private func waitForServer(_ check: ([String: Any]) -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(15)
        while Date.now < deadline {
            if let list = try? call("Preferences/get", [:])["list"] as? [[String: Any]],
                let object = list.first,
                check(object)
            {
                return true
            }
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
