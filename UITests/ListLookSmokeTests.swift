import XCTest

/// Settings → Reading and lists (pl_mail#1128): a row-look switch and the send
/// wait, set on the phone, are what the server holds, and the list redraws by
/// them. Puts them back afterwards.
final class ListLookSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the list look test.")
        try putBack()

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    override func tearDownWithError() throws {
        try putBack()
    }

    func testTheRowLookAndSendWaitReachTheServer() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()

        let reading = app.buttons["settings-reading"]
        _ = app.buttons["settings-profile"].waitForExistence(timeout: timeout)
        for _ in 0..<4 where reading.isHittable == false { app.swipeUp() }
        reading.tap()

        let look = app.buttons["prefs-list-look"]
        for _ in 0..<4 where look.isHittable == false { app.swipeUp() }
        XCTAssertTrue(look.waitForExistence(timeout: timeout), "No How rows look.")
        look.tap()
        let avatars = app.switches["list-avatars"]
        XCTAssertTrue(avatars.waitForExistence(timeout: timeout), "No avatars switch.")
        avatars.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(
            waitFor {
                (self.preferences()["messageList"] as? [String: Any])?["avatars"] as? Bool == false
            }, "The avatars switch never reached the server.")
        attach("look")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let feedback = app.buttons["prefs-send-feedback"].firstMatch
        for _ in 0..<4 where feedback.isHittable == false { app.swipeUp() }
        feedback.tap()
        let wait = app.buttons["Wait until it is sent"].firstMatch
        XCTAssertTrue(wait.waitForExistence(timeout: 5), "No send feedback choices.")
        wait.tap()
        XCTAssertTrue(
            waitFor { self.preferences()["sendFeedback"] as? String == "hold" },
            "The send wait never reached the server.")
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
                    "singleton": [
                        "messageList": ["avatars": true], "sendFeedback": "optimistic",
                    ]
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
