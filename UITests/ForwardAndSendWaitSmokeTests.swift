import XCTest

/// The two writing choices of pl_mail#1128, in the composer: a forward opens
/// with its original showing when Settings says not to fold it, and with
/// "Wait until it is sent" the composer only closes once the server has the
/// message. Puts both back afterwards.
final class ForwardAndSendWaitSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    private let timeout: TimeInterval = 30

    private var server: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_SERVER"] }
    private var token: String? { ProcessInfo.processInfo.environment["PLMAIL_TEST_TOKEN"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(
            server == nil || token == nil,
            "Set PLMAIL_TEST_SERVER and PLMAIL_TEST_TOKEN to run the forward test.")
        try TestServer().preferences(["forwardQuoteFolded": false, "sendFeedback": "hold"])

        app = XCUIApplication()
        app.launchArguments += ["-plmail.resetForUITests", "YES"]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    override func tearDownWithError() throws {
        guard server != nil, token != nil else { return }
        try putBack()
    }

    func testAForwardShowsItsOriginalAndSendWaitsForTheServer() throws {
        let before = try submissions()
        try signIn()

        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: timeout), "The list never appeared.")
        // A message no other test looks at: the forward joins its
        // conversation for good (the server keeps trashed mail in a thread).
        let row = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", "E2E Attachment"))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "No E2E Attachment message.")
        row.tap()
        let forward = app.buttons["Forward"]
        XCTAssertTrue(forward.waitForExistence(timeout: timeout), "The reader never opened.")
        forward.tap()

        // The original sits under the body, below the fold, where a Form
        // has not built its row yet: the disclosure's own state says whether
        // it is open.
        let toggle = app.buttons["compose-quote-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: timeout), "No quoted original.")
        XCTAssertEqual(toggle.label, "Fold", "The original is folded, against Settings.")
        attach("unfolded")
        toggle.tap()
        XCTAssertEqual(toggle.label, "Show", "Fold did not fold.")

        let to = app.textFields.element(boundBy: 0)
        to.tap()
        // Someone without a key: to mailbox@e2e.test the lock picks
        // encryption, and a freshly reset device has its keys locked.
        to.typeText("support@plmail.test\n")
        allowContactsIfAsked()

        let send = app.buttons["Send"].firstMatch
        send.tap()
        // The reader's buttons stay in the tree under the sheet; the sheet's
        // own Send going away is what says it closed.
        if send.waitForNonExistence(timeout: timeout) == false {
            attach("still-open")
            XCTFail("The composer did not close on send.")
        }
        // Closed means the server had it: the submission is there at once,
        // not after the outbox gets round to it.
        XCTAssertGreaterThan(
            try submissions(), before, "The composer closed before the server had the message.")
    }

    /// How many "Fwd:" messages the server holds, sent or on their way.
    private func submissions() throws -> Int {
        let answer = try TestServer().call(
            "Email/query",
            [
                "accountId": "1", "filter": ["subject": "Fwd:"], "calculateTotal": true,
                "limit": 1,
            ], using: ["urn:ietf:params:jmap:mail"])
        return answer["total"] as? Int ?? 0
    }

    /// The composer's address-book suggestions ask for Contacts once; the
    /// system sheet would sit over everything this test taps.
    private func allowContactsIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let share = springboard.buttons.matching(
            NSPredicate(
                format:
                    "label BEGINSWITH 'Share All' OR label BEGINSWITH 'Alle' OR label == 'Allow'")
        ).firstMatch
        if share.waitForExistence(timeout: 2) { share.tap() }
    }

    private func putBack() throws {
        try TestServer().preferences(["forwardQuoteFolded": true, "sendFeedback": "optimistic"])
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
