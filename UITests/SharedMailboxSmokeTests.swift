import XCTest

/// A mailbox shared with the user, against a real server (#14, pl_mail#598):
/// it has a section of its own, its mail stays out of the user's Inbox unless
/// they put it there, its own Inbox lists it, archiving there is refused with
/// the reason before anything moves, and the From picker offers its address
/// "on behalf".
///
/// Needs `app:test:seed-shared-mailbox --email=<owner>
/// --member=<user>:read+on-behalf`, and the user's unified inboxes with
/// id "1" first.
///
///     TEST_RUNNER_PLMAIL_TEST_SERVER=http://127.0.0.1:8001 \
///     TEST_RUNNER_PLMAIL_TEST_TOKEN=plmail_… \
///     xcodebuild test -only-testing:plMailUITests/SharedMailboxSmokeTests …
final class SharedMailboxSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the shared mailbox test.")

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    override func tearDownWithError() throws {
        if server != nil, token != nil { try putSupport(inInbox: nil) }
    }

    func testASharedMailboxIsItsOwnAndMayNotBeMoved() throws {
        try putSupport(inInbox: nil)
        try signIn()

        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: timeout), "The list never appeared.")
        XCTAssertTrue(
            list.buttons.element(boundBy: 0).waitForExistence(timeout: timeout),
            "The Inbox is empty.")
        XCTAssertFalse(
            app.staticTexts["Order 4411 never arrived"].exists,
            "The shared mailbox's mail is in the user's own Inbox.")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Contacts"].waitForExistence(timeout: timeout), "No sidebar.")
        // Below the user's own folders and the other workspaces.
        app.swipeUp()

        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Shared mailboxes'"))
                .firstMatch.waitForExistence(timeout: timeout),
            "No Shared mailboxes section.")
        let support = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Support'"))
            .firstMatch
        XCTAssertTrue(support.waitForExistence(timeout: timeout), "No Support mailbox row.")
        attach("sidebar")
        support.tap()
        // Support is the last section; its folders open below the fold.
        app.swipeUp()

        let inboxes = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Inbox'"))
        let supportInbox = inboxes.element(boundBy: inboxes.count - 1)
        XCTAssertTrue(supportInbox.waitForExistence(timeout: timeout), "No Inbox under Support.")
        supportInbox.tap()

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Order 4411'"))
            .firstMatch
        XCTAssertTrue(
            row.waitForExistence(timeout: timeout), "Support's Inbox does not list its mail.")
        row.press(forDuration: 1.2)
        let archive = app.buttons["Archive"]
        XCTAssertTrue(archive.waitForExistence(timeout: 5), "No Archive in the row menu.")
        archive.tap()

        XCTAssertTrue(
            app.staticTexts["You can't move or label mail in this shared mailbox."]
                .waitForExistence(timeout: 10),
            "Archiving without the organise right was not refused with the reason.")
        XCTAssertTrue(row.exists, "The row was moved although the archive was refused.")
        attach("refused")
    }

    func testPutInTheInboxItJoinsItAndSendsOnBehalf() throws {
        try putSupport(inInbox: "1")
        try signIn()

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Order 4411'"))
            .firstMatch
        XCTAssertTrue(
            row.waitForExistence(timeout: timeout),
            "The shared mailbox the user put in their Inbox is not in it.")
        attach("joined")

        app.buttons["New message"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10), "No composer.")
        let from = app.buttons["compose-from"]
        XCTAssertTrue(from.waitForExistence(timeout: 10), "No From picker.")
        from.tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'on behalf'")).firstMatch
                .waitForExistence(timeout: 5),
            "The shared address is not offered on behalf.")
        attach("from")
    }

    /// Sets which unified inbox lists Support, straight over JMAP.
    private func putSupport(inInbox inbox: String?) throws {
        let base = try XCTUnwrap(server)
        var request = URLRequest(url: try XCTUnwrap(URL(string: base + "/jmap/api")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(try XCTUnwrap(token))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let update: [String: Any] = ["unifiedInboxId": inbox ?? NSNull()]
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "using": ["urn:ietf:params:jmap:core", "urn:plmail:params:jmap:shared-mailbox"],
            "methodCalls": [["SharedMailbox/get", [String: Any](), "g"]],
        ])
        let list = try call(request)
        let mailboxes = (list["list"] as? [[String: Any]]) ?? []
        let id = try XCTUnwrap(
            mailboxes.first { ($0["name"] as? String) == "Support" }?["id"] as? String,
            "Support is not shared with the test user.")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "using": ["urn:ietf:params:jmap:core", "urn:plmail:params:jmap:shared-mailbox"],
            "methodCalls": [["SharedMailbox/set", ["update": [id: update]], "s"]],
        ])
        _ = try call(request)
    }

    private func call(_ request: URLRequest) throws -> [String: Any] {
        let done = expectation(description: "JMAP")
        nonisolated(unsafe) var body: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            body = data
            done.fulfill()
        }
        .resume()
        wait(for: [done], timeout: 15)
        let json = try JSONSerialization.jsonObject(with: try XCTUnwrap(body)) as? [String: Any]
        let responses = try XCTUnwrap(json?["methodResponses"] as? [[Any]])
        return try XCTUnwrap(responses.first?[1] as? [String: Any])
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
