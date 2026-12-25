import XCTest

/// Encrypted mail in a shared mailbox with a key of its own (#45), against a
/// real server: a member opens mail sealed to the mailbox with their copy of
/// its key, and writes from it signed and encrypted with that key.
///
/// Needs a user with a keyring who is a member of a "Support" mailbox with
/// `organize+as`, whose owner shared their key with it on the web, and in it a
/// mail made with Packages/PLMail/Tools/pgp-vectors/seal-for-mailbox.mjs.
/// Skips without. `PLMAIL_TEST_PASSWORD` is the user's.
final class MailboxKeySmokeTests: ServerTestCase {
    private let password = ProcessInfo.processInfo.environment["PLMAIL_TEST_PASSWORD"] ?? ""
    private let using = [
        "urn:ietf:params:jmap:core", "urn:ietf:params:jmap:mail", "urn:plmail:params:jmap:keys",
    ]
    private var mailbox = ""
    private var isHeld = false

    override func prepareServer(_ api: TestServer) throws {
        try XCTSkipIf(password.isEmpty, "Set PLMAIL_TEST_PASSWORD to a user with keys.")
        let accounts = try api.session()["accounts"] as? [String: [String: Any]] ?? [:]
        for (id, account) in accounts {
            let capabilities = account["accountCapabilities"] as? [String: Any]
            let keys = capabilities?["urn:plmail:params:jmap:keys"] as? [String: Any]
            guard let key = keys?["mailboxKey"] as? [String: Any] else { continue }
            mailbox = id
            isHeld = key["held"] as? Bool == true
        }
        try XCTSkipIf(mailbox.isEmpty, "No shared mailbox with a key of its own.")
    }

    func testAMemberReadsAndWritesWithTheMailboxesKey() throws {
        try XCTSkipUnless(isHeld, "The user was not handed the mailbox's key.")
        try signIn()
        unlockKeys(with: password)

        openSupport()
        row("Sealed for the desk").tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'courier at noon'"))
                .firstMatch.waitForExistence(timeout: timeout),
            "The mailbox's mail did not open. Tree:\n\(app.debugDescription)")
        attach("mailbox-opened")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["New message"].tap()
        let to = app.textFields.element(boundBy: 0)
        XCTAssertTrue(to.waitForExistence(timeout: timeout), "The composer never opened.")
        to.tap()
        to.typeText("support@plmail.test")
        allowContactsIfAsked()
        let from = app.buttons["compose-from"]
        if from.label.contains("support@plmail.test") == false {
            from.tap()
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'support@plmail.test'"))
                .firstMatch.tap()
        }
        let subject = "Desk \(Int.random(in: 1000...9999))"
        app.textFields["Subject"].tap()
        app.textFields["Subject"].typeText(subject)
        app.textViews.element(boundBy: 0).tap()
        app.typeText("The courier came early.")

        let lock = app.buttons["compose-encryption"]
        XCTAssertTrue(lock.waitForExistence(timeout: timeout), "No lock in the composer.")
        let deadline = Date.now.addingTimeInterval(timeout)
        while lock.label != "Encrypted", Date.now < deadline {
            _ = lock.waitForExistence(timeout: 1)
        }
        XCTAssertEqual(lock.label, "Encrypted", "It would not go encrypted.")
        attach("mailbox-compose")
        app.buttons["Send"].firstMatch.tap()

        var state: String?
        let sent = Date.now.addingTimeInterval(60)
        while state == nil, Date.now < sent {
            Thread.sleep(forTimeInterval: 1)
            state = try sealed(subject, TestServer())
        }
        XCTAssertEqual(state, "pgp_encrypted", "It did not go out from the mailbox encrypted.")
    }

    func testAMemberWithoutTheKeyIsTold() throws {
        try XCTSkipIf(isHeld, "The user holds the mailbox's key.")
        try signIn()
        unlockKeys(with: password)

        openSupport()
        row("Sealed for the desk").tap()
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS 'Waiting for this mailbox'"))
                .firstMatch.waitForExistence(timeout: timeout),
            "Nothing says the key is missing. Tree:\n\(app.debugDescription)")
        attach("mailbox-waiting")
    }

    private func openSupport() {
        if app.buttons["Contacts"].exists == false {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(app.buttons["Contacts"].waitForExistence(timeout: timeout), "No sidebar.")
        app.swipeUp()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Support'")).firstMatch.tap()
        app.swipeUp()
        let inboxes = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Inbox'"))
        inboxes.element(boundBy: inboxes.count - 1).tap()
    }

    /// How the mailbox's own copy of the sent message is encrypted. Its
    /// subject is protected, so only the sent folder's newest can be asked.
    private func sealed(_ subject: String, _ api: TestServer) throws -> String? {
        let ids = try api.call(
            "Email/query",
            [
                "accountId": mailbox, "limit": 5,
                "sort": [["property": "receivedAt", "isAscending": false]],
                "filter": ["from": "support@plmail.test"],
            ], using: using)["ids"]
        let found = try api.call(
            "Email/get",
            [
                "accountId": mailbox, "ids": ids ?? [String](),
                "properties": ["subject", "cryptoType", "sentAt"],
            ], using: using)
        return (found["list"] as? [[String: Any]])?.first {
            $0["cryptoType"] is String && $0["subject"] as? String != "Sealed for the desk"
        }?["cryptoType"] as? String
    }
}
