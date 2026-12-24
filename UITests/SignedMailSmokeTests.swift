import XCTest

/// Signed mail and the encryption choices made in Settings, against a real
/// server (#44): what a signature says is shown, text inside a signature is
/// read, mail goes out signed when that is switched on, and an account that
/// keeps decrypted mail gets it handed over.
///
/// Needs the user and the mails of ``SMIMEMailSmokeTests``, and for the last
/// test an account set to keep decrypted mail; each skips without.
final class SignedMailSmokeTests: ServerTestCase {
    private let password = ProcessInfo.processInfo.environment["PLMAIL_TEST_PASSWORD"] ?? ""
    private let mail = ["urn:ietf:params:jmap:mail", "urn:plmail:params:jmap:keys"]
    private let subject = "Orchard \(Int.random(in: 1000...9999))"
    private var signsPlainMail: Any?

    override func prepareServer(_ api: TestServer) throws {
        try XCTSkipIf(password.isEmpty, "Set PLMAIL_TEST_PASSWORD to a user with keys.")
    }

    override func tearDownWithError() throws {
        if let signsPlainMail {
            try TestServer().preferences(["signPlainMail": signsPlainMail])
        }
    }

    func testASignatureSaysWhatTheServerFound() throws {
        try signIn()

        for (mail, verdict, text) in [
            ("Signed by the contact", "nothing confirms who signed it", "in the cellar"),
            ("Signed, then changed", "The signature doesn't match", "in the garden"),
            // Its text is inside the signature, where the server has none.
            ("Signed all in one", "Signed by sender@e2e.test", "in the cellar"),
        ] {
            scrollToRow(mail).tap()
            let notice = app.descendants(matching: .any)["signature-notice"].firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout: timeout), "“\(mail)” says nothing.")
            XCTAssertTrue(
                notice.label.contains(verdict), "“\(mail)” says “\(notice.label)”.")
            XCTAssertTrue(
                app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
                    .waitForExistence(timeout: timeout),
                "The text of “\(mail)” is not shown.")
            attach("signed-\(mail.suffix(7).lowercased())")
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    func testMailGoesOutSignedWhenSwitchedOn() throws {
        let api = try TestServer()
        signsPlainMail = try XCTUnwrap(
            (api.call(
                "Preferences/get", [:], using: ["urn:plmail:params:jmap:preferences"])["list"]
                as? [[String: Any]])?.first?["signPlainMail"])
        try api.preferences(["signPlainMail": true])
        try signIn()
        unlockKeys(with: password)

        app.buttons["New message"].firstMatch.tap()
        let to = app.textFields.element(boundBy: 0)
        XCTAssertTrue(to.waitForExistence(timeout: timeout), "The composer never opened.")
        to.tap()
        to.typeText("stranger@example.org")
        allowContactsIfAsked()
        app.textFields["Subject"].tap()
        app.textFields["Subject"].typeText(subject)
        app.textViews.element(boundBy: 0).tap()
        app.typeText("The apples are ripe.")
        app.swipeDown()

        let note = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'not encrypted.'")).firstMatch
        XCTAssertTrue(
            note.waitForExistence(timeout: timeout),
            "The composer does not say it is signed. Tree:\n\(app.debugDescription)")
        attach("signed-compose")
        app.buttons["Send"].firstMatch.tap()

        let deadline = Date.now.addingTimeInterval(60)
        var sent: [String: Any]?
        while sent == nil, Date.now < deadline {
            Thread.sleep(forTimeInterval: 1)
            sent = try newestSigned(api)
        }
        let email = try XCTUnwrap(sent, "The server never got a signed message.")
        XCTAssertEqual(email["cryptoType"] as? String, "smime_signed")

        // The draft it was written in is thrown away, which here means Trash.
        let trash = try XCTUnwrap(
            (api.call("Mailbox/get", ["accountId": try account(api)], using: mail)["list"]
                as? [[String: Any]])?.first { $0["role"] as? String == "trash" }?["id"] as? String)
        var isDraftGone = false
        while isDraftGone == false, Date.now < deadline {
            Thread.sleep(forTimeInterval: 1)
            isDraftGone = try emails(api, matching: ["to": "stranger@example.org"])
                .filter { $0["subject"] as? String == subject && $0["cryptoType"] is NSNull }
                .allSatisfy { ($0["mailboxIds"] as? [String: Any])?[trash] != nil }
        }
        XCTAssertTrue(isDraftGone, "The unsigned draft was left behind.")
    }

    func testAnAccountThatKeepsDecryptedMailGetsIt() throws {
        let api = try TestServer()
        let account = try account(api)
        let accounts = try api.session()["accounts"] as? [String: [String: Any]]
        let capabilities = accounts?[account]?["accountCapabilities"] as? [String: Any]
        let keys = capabilities?["urn:plmail:params:jmap:keys"] as? [String: Any]
        try XCTSkipUnless(
            keys?["keepsDecryptedMail"] as? Bool == true, "The account keeps no decrypted mail.")

        try signIn()
        unlockKeys(with: password)
        // Leaving and coming back syncs, and the hand-over follows a sync.
        XCUIDevice.shared.press(.home)
        app.activate()

        let deadline = Date.now.addingTimeInterval(90)
        var isKept = false
        while isKept == false, Date.now < deadline {
            Thread.sleep(forTimeInterval: 2)
            isKept = try emails(api, matching: ["subject": "Sealed by the contact"])
                .contains { $0["decryptedOnServer"] as? Bool == true }
        }
        XCTAssertTrue(isKept, "The opened message never reached the server.")

        scrollToRow("Sealed by the contact").tap()
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS 'stored readable'")).firstMatch
                .waitForExistence(timeout: timeout), "Not said to be readable on the server.")
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS 'in the cellar'")).firstMatch
                .waitForExistence(timeout: timeout), "The kept text is not shown.")
        attach("kept-readable")
    }

    private func account(_ api: TestServer) throws -> String {
        try XCTUnwrap(
            (try api.session()["accounts"] as? [String: Any])?.keys.sorted().first {
                $0 != "local"
            })
    }

    private func emails(
        _ api: TestServer, matching filter: [String: Any]
    ) throws -> [[String: Any]] {
        let account = try account(api)
        let ids = try api.call(
            "Email/query", ["accountId": account, "limit": 5, "filter": filter], using: mail)["ids"]
        let found = try api.call(
            "Email/get",
            [
                "accountId": account, "ids": ids ?? [String](),
                "properties": ["subject", "cryptoType", "mailboxIds", "decryptedOnServer"],
            ], using: mail)
        return found["list"] as? [[String: Any]] ?? []
    }

    private func newestSigned(_ api: TestServer) throws -> [String: Any]? {
        try emails(api, matching: ["to": "stranger@example.org"]).first {
            $0["subject"] as? String == subject && $0["cryptoType"] is String
        }
    }
}
