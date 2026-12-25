import XCTest

/// Settings → Inboxes and tabs (pl_mail#1124): a tab made, a built-in switched
/// off and an inbox made on the phone are what the server then holds. Puts
/// everything back afterwards.
final class InboxesSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the inboxes test.")
        try putBack()

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    override func tearDownWithError() throws {
        try putBack()
    }

    func testTabsAndInboxesChangedHereReachTheServer() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")
        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        app.buttons["Settings"].firstMatch.tap()

        // Settings → Inbox → its page, from the server's catalogue (pl_mail#1030).
        let area = app.buttons["catalogue-area-inbox"]
        XCTAssertTrue(area.waitForExistence(timeout: timeout), "No Inbox in Settings.")
        for _ in 0..<4 where area.isHittable == false { app.swipeUp() }
        area.tap()
        let page = app.buttons["catalogue-page-inboxes"]
        XCTAssertTrue(page.waitForExistence(timeout: timeout), "No unified inboxes in Settings.")
        page.tap()

        // A tab of one's own.
        let newTab = app.buttons["new-tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: timeout), "The screen never opened.")
        newTab.tap()
        let tabName = app.alerts.textFields.firstMatch
        XCTAssertTrue(tabName.waitForExistence(timeout: 5), "No name asked for.")
        tabName.typeText("UITest tab")
        app.alerts.buttons["Add"].tapWhenStill()
        XCTAssertTrue(
            waitFor { self.tabs().contains { $0["name"] as? String == "UITest tab" } },
            "The tab never reached the server.")

        // A built-in switched off.
        let social = app.switches["tab-social"]
        XCTAssertTrue(social.waitForExistence(timeout: timeout), "No Social switch.")
        social.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(
            waitFor {
                self.tabs().contains {
                    $0["id"] as? String == "social" && $0["isEnabled"] as? Bool == false
                }
            }, "Social was never switched off.")
        attach("tabs")

        // An inbox with one account in it.
        let newInbox = app.buttons["new-inbox"]
        XCTAssertTrue(newInbox.waitForExistence(timeout: timeout), "No New inbox.")
        newInbox.tap()
        let inboxName = app.textFields["inbox-name"]
        XCTAssertTrue(inboxName.waitForExistence(timeout: timeout), "The editor never opened.")
        inboxName.tap()
        inboxName.typeText("UITest inbox")
        app.keyboards.buttons["Return"].tap()
        let account = app.switches.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "inbox-account-")
        ).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 5), "No accounts to choose.")
        account.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        attach("editor")
        app.buttons["inbox-save"].tap()
        XCTAssertTrue(
            waitFor {
                self.inboxes().contains {
                    $0["name"] as? String == "UITest inbox"
                        && ($0["accountIds"] as? [Any])?.count == 1
                }
            }, "The inbox never reached the server.")
        XCTAssertTrue(
            app.buttons["inbox-UITest inbox"].waitForExistence(timeout: timeout),
            "The new inbox is not listed.")
        attach("list")
    }

    /// A tab of the user's own, holding one conversation, is in the inbox's
    /// strip and lists that conversation.
    func testATabOfOnesOwnIsInTheStrip() throws {
        let created = try call(
            "InboxTab/set", ["accountId": accountId, "create": ["t": ["name": "UITest Parcels"]]])
        let tab =
            try XCTUnwrap(
                (created["created"] as? [String: Any])?["t"] as? [String: Any])["id"] as? String
        let inbox = try XCTUnwrap(
            (try call("Mailbox/get", ["accountId": accountId, "ids": NSNull()])["list"]
                as? [[String: Any]])?.first { $0["role"] as? String == "inbox" }?["id"])
        let query = try call(
            "Email/query",
            ["accountId": accountId, "filter": ["inMailbox": inbox], "limit": 1])
        let email = try XCTUnwrap((query["ids"] as? [String])?.first)
        let thread = try XCTUnwrap(
            (try call(
                "Email/get", ["accountId": accountId, "ids": [email], "properties": ["threadId"]])[
                    "list"] as? [[String: Any]])?.first?["threadId"] as? String)
        _ = try call(
            "Thread/set", ["accountId": accountId, "update": [thread: ["inboxTab": tab]]])

        try signIn()
        let strip = app.buttons["UITest Parcels"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: timeout), "The tab is not in the strip.")
        strip.tap()
        XCTAssertTrue(
            app.collectionViews.firstMatch.cells.firstMatch.waitForExistence(timeout: timeout),
            "The tab lists nothing.")
        attach("strip")
    }

    // MARK: - The server, directly

    private lazy var accountId: String = {
        guard let server, let token, let url = URL(string: "\(server)/jmap/session") else {
            return ""
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var body: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            body = data
            done.signal()
        }.resume()
        done.wait()
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let primary = json?["primaryAccounts"] as? [String: String]
        return primary?["urn:ietf:params:jmap:mail"] ?? ""
    }()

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

    private func tabs() -> [[String: Any]] {
        (try? call("InboxTab/get", ["accountId": accountId, "ids": NSNull()])["list"]
            as? [[String: Any]]) ?? []
    }

    private func inboxes() -> [[String: Any]] {
        (try? call("UnifiedInbox/get", ["accountId": accountId, "ids": NSNull()])["list"]
            as? [[String: Any]]) ?? []
    }

    /// Removes what the test made and switches Social back on.
    private func putBack() throws {
        let tabIds = tabs().filter { ($0["name"] as? String)?.hasPrefix("UITest") == true }
            .compactMap { $0["id"] as? String }
        _ = try call(
            "InboxTab/set",
            ["accountId": accountId, "destroy": tabIds, "update": ["social": ["isEnabled": true]]])
        let inboxIds = inboxes().filter { ($0["name"] as? String)?.hasPrefix("UITest") == true }
            .compactMap { $0["id"] as? String }
        if !inboxIds.isEmpty {
            _ = try call("UnifiedInbox/set", ["accountId": accountId, "destroy": inboxIds])
        }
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
