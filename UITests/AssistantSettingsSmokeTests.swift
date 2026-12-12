import XCTest

/// Settings → Assistant (pl_mail#1126): what is told the assistant and how much
/// of a conversation it reads, set on the phone, is what the server holds.
/// Puts both back afterwards.
final class AssistantSettingsSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the assistant settings test.")
        try putBack()

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    override func tearDownWithError() throws {
        try putBack()
    }

    func testWhatIsToldTheAssistantReachesTheServer() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()

        let row = app.buttons["settings-assistant"]
        _ = app.buttons["settings-profile"].waitForExistence(timeout: timeout)
        for _ in 0..<4 where row.isHittable == false { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No Assistant in Settings.")
        row.tap()

        let context = app.buttons["assistant-reply-context"].firstMatch
        XCTAssertTrue(context.waitForExistence(timeout: timeout), "The screen never opened.")
        context.tap()
        let whole = app.buttons["The whole conversation"].firstMatch
        XCTAssertTrue(whole.waitForExistence(timeout: 5), "No reply context choices.")
        whole.tap()
        XCTAssertTrue(
            waitFor { self.preferences()["assistantReplyContext"] as? String == "thread" },
            "The reply context never reached the server.")

        let about = app.textViews["assistant-about-me"]
        XCTAssertTrue(about.waitForExistence(timeout: 5), "No About you.")
        about.tap()
        about.typeText("UITest bakery")
        app.buttons["assistant-save"].tap()
        XCTAssertTrue(
            waitFor { self.preferences()["assistantAboutMe"] as? String == "UITest bakery" },
            "About you never reached the server.")
        attach("assistant")
    }

    // MARK: - The server, directly

    private func call(_ method: String, _ arguments: [String: Any]) throws -> [String: Any] {
        var request = URLRequest(
            url: try XCTUnwrap(URL(string: "\(try XCTUnwrap(server))/jmap/api")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(try XCTUnwrap(token))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "using": [
                "urn:ietf:params:jmap:core", "urn:ietf:params:jmap:mail",
                "urn:plmail:params:jmap:inboxtabs",
                "urn:plmail:params:jmap:unifiedinboxes",
            ],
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

    private func preferences() -> [String: Any] {
        ((try? call("Preferences/get", ["ids": NSNull()])["list"]) as? [[String: Any]])?.first
            ?? [:]
    }

    private func putBack() throws {
        _ = try call(
            "Preferences/set",
            [
                "update": [
                    "singleton": ["assistantAboutMe": "", "assistantReplyContext": "message"]
                ]
            ])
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
