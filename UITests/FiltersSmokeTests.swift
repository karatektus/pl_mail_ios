import XCTest

/// Settings → Filters (pl_mail#1121): a filter written on the phone is the
/// one the server then holds. Removes it afterwards.
final class FiltersSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the filters test.")
        try removeTestRules()

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    override func tearDownWithError() throws {
        try removeTestRules()
    }

    func testAFilterWrittenHereReachesTheServer() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()

        let filters = app.buttons["settings-filters"]
        XCTAssertTrue(filters.waitForExistence(timeout: timeout), "No Filters in Settings.")
        filters.tap()
        let new = app.buttons["filter-new"]
        XCTAssertTrue(new.waitForExistence(timeout: timeout), "The filter list never opened.")
        new.tap()

        let name = app.textFields["filter-name"]
        XCTAssertTrue(name.waitForExistence(timeout: timeout), "The editor never opened.")
        name.tap()
        name.typeText("UITest stars")

        app.keyboards.buttons["Return"].tap()
        app.buttons["Add condition"].firstMatch.tap()
        let subjectItem = app.buttons["Subject contains"].firstMatch
        for _ in 0..<3 where !subjectItem.exists {
            app.buttons["filter-condition-field:0"].firstMatch.tap()
            _ = subjectItem.waitForExistence(timeout: 2)
        }
        subjectItem.tap()
        let subject = app.textFields["filter-condition-value:0"]
        XCTAssertTrue(subject.waitForExistence(timeout: 5), "No subject condition.")
        subject.tap()
        subject.typeText("ui-filter")
        app.keyboards.buttons["Return"].tap()

        let star = app.buttons["Star"].firstMatch
        for _ in 0..<3 where !star.exists {
            app.buttons["filter-action-type:0"].firstMatch.tap()
            _ = star.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(star.exists, "Star is not among the actions.")
        star.tap()
        attach("editor")

        app.buttons["filter-save"].tap()
        XCTAssertTrue(
            app.staticTexts["UITest stars"].waitForExistence(timeout: timeout),
            "The new filter is not listed.")
        attach("list")
        XCTAssertTrue(
            waitForServer { rule in
                let actions = rule["actions"] as? [[String: Any]]
                let conditions = rule["conditions"] as? [String: Any]
                return actions?.first?["type"] as? String == "star"
                    && conditions?["subject"] as? String == "ui-filter"
            }, "The filter never reached the server as written.")
    }

    // MARK: - The server, directly

    private func call(_ method: String, _ arguments: [String: Any]) throws -> [String: Any] {
        var request = URLRequest(
            url: try XCTUnwrap(URL(string: "\(try XCTUnwrap(server))/jmap/api")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(try XCTUnwrap(token))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "using": ["urn:ietf:params:jmap:core", "urn:plmail:params:jmap:rules"],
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

    private func rules() -> [[String: Any]] {
        (try? call("MailRule/get", ["ids": NSNull()])["list"] as? [[String: Any]]) ?? []
    }

    private func removeTestRules() throws {
        let ids = rules().filter { ($0["name"] as? String)?.hasPrefix("UITest") == true }.compactMap
        {
            $0["id"] as? String
        }
        if !ids.isEmpty { _ = try call("MailRule/set", ["destroy": ids]) }
    }

    private func waitForServer(_ check: ([String: Any]) -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(15)
        while Date.now < deadline {
            if let rule = rules().first(where: {
                ($0["name"] as? String)?.hasPrefix("UITest") == true
            }),
                check(rule)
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
