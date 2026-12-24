import XCTest

/// S/MIME against a real server (#39): mail another program sealed opens and
/// says who signed it, what cannot be opened says why, and a message to
/// somebody who has a certificate and no key goes out with S/MIME.
///
/// Needs a user who signed in on the web and imported the test certificate
/// there, and the mails Packages/PLMail/Tools/smime-vectors/deliver.sh
/// delivers. `PLMAIL_TEST_PASSWORD` is that user's; without it, skips.
final class SMIMEMailSmokeTests: ServerTestCase {
    private let password = ProcessInfo.processInfo.environment["PLMAIL_TEST_PASSWORD"] ?? ""
    private let subject = "Cellar \(Int.random(in: 1000...9999))"

    override func prepareServer(_ api: TestServer) throws {
        try XCTSkipIf(password.isEmpty, "Set PLMAIL_TEST_PASSWORD to a user with keys.")
        let ring = try api.call("Keyring/get", [:], using: ["urn:plmail:params:jmap:keys"])
        let certificates = (ring["list"] as? [[String: Any]])?.first?["smimeCertificates"]
        try XCTSkipIf(
            (certificates as? [Any] ?? []).isEmpty, "The user has no S/MIME certificate.")
    }

    func testSealedMailOpensOrSaysWhyNot() throws {
        try signIn()
        unlockKeys(with: password)

        open("Sealed by the contact")
        XCTAssertTrue(
            notice("Signer not confirmed").waitForExistence(timeout: timeout),
            "Not opened, or the signature not judged. Tree:\n\(app.debugDescription)")
        XCTAssertTrue(
            notice("The plan is in the cellar.").waitForExistence(timeout: timeout),
            "The decrypted body is not shown.")
        attach("smime-opened")
        back()

        for (mail, reason) in [
            ("Changed on the way", "Signature doesn't match"),
            ("Sealed for somebody else", "None of your certificates opens this message."),
            ("Sealed with Camellia", "a cipher plMail can't open"),
        ] {
            open(mail)
            XCTAssertTrue(
                notice(reason).waitForExistence(timeout: timeout),
                "“\(mail)” does not say “\(reason)”. Tree:\n\(app.debugDescription)")
            attach("smime-\(mail.prefix(7).lowercased())")
            back()
        }
    }

    func testAMessageIsSealedWithSMIME() throws {
        try signIn()
        unlockKeys(with: password)

        app.buttons["New message"].firstMatch.tap()
        let to = app.textFields.element(boundBy: 0)
        XCTAssertTrue(to.waitForExistence(timeout: timeout), "The composer never opened.")
        to.tap()
        to.typeText("sender@e2e.test")
        // At once: until it is answered, every further step waits a minute.
        allowContactsIfAsked()
        app.textFields["Subject"].tap()
        app.textFields["Subject"].typeText(subject)
        app.textViews.element(boundBy: 0).tap()
        app.typeText("The key is under the mat.")

        let lock = app.buttons["compose-encryption"]
        XCTAssertTrue(lock.waitForExistence(timeout: timeout), "No lock in the composer.")
        let encrypted = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == 'Encrypted'"), object: lock)
        XCTAssertEqual(XCTWaiter.wait(for: [encrypted], timeout: timeout), .completed)
        app.swipeDown()
        attach("smime-compose")
        app.buttons["Send"].firstMatch.tap()

        let api = try TestServer()
        let deadline = Date.now.addingTimeInterval(60)
        var sent: [String: Any]?
        while sent == nil, Date.now < deadline {
            Thread.sleep(forTimeInterval: 1)
            sent = try newestSealed(api)
        }
        let email = try XCTUnwrap(sent, "The server never got the sealed message.")
        XCTAssertEqual(email["subject"] as? String, "...", "The subject went out readable.")
    }

    /// The newest S/MIME message to the contact, made since the test began.
    private func newestSealed(_ api: TestServer) throws -> [String: Any]? {
        let using = ["urn:ietf:params:jmap:mail", "urn:plmail:params:jmap:keys"]
        let account = try XCTUnwrap(
            (try api.session()["accounts"] as? [String: Any])?.keys.sorted().first {
                $0 != "local"
            })
        let ids = try api.call(
            "Email/query",
            [
                "accountId": account, "limit": 5, "filter": ["to": "sender@e2e.test"],
                "sort": [["property": "receivedAt", "isAscending": false]],
            ], using: using)["ids"]
        let found = try api.call(
            "Email/get",
            [
                "accountId": account, "ids": ids ?? [String](),
                "properties": ["subject", "cryptoType", "receivedAt"],
            ], using: using)
        let started = ISO8601DateFormatter().string(from: began)
        return (found["list"] as? [[String: Any]] ?? []).first {
            $0["cryptoType"] as? String == "smime_encrypted"
                && ($0["receivedAt"] as? String ?? "") >= started
        }
    }

    private let began = Date.now

    private func open(_ subject: String) {
        scrollToRow(subject).tap()
    }

    private func back() {
        app.navigationBars.buttons.firstMatch.tap()
    }

    private func notice(_ text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
}
