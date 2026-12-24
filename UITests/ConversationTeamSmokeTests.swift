import XCTest

/// Working together in a shared mailbox (#16), with a second person played
/// over JMAP: they are seen in the conversation, it is given to them and says
/// so in the list, and they are told about the reply being written.
///
/// Needs `app:test:seed-shared-mailbox --email=<owner>
/// --member=<user>:read+on-behalf`, and the owner's token in
/// `TEST_RUNNER_PLMAIL_TEST_TEAMMATE_TOKEN`.
final class ConversationTeamSmokeTests: ServerTestCase {
    private var teammate: TestServer!
    private var account = ""
    private var thread = ""
    /// What the test put there, to be taken away again.
    private var made: [String] = []
    private let subject = "A shelf for the office \(Int.random(in: 1000...9999))"

    private let mail = "urn:ietf:params:jmap:mail"

    override func prepareServer(_ api: TestServer) throws {
        let token = try XCTUnwrap(
            ProcessInfo.processInfo.environment["PLMAIL_TEST_TEAMMATE_TOKEN"],
            "Set PLMAIL_TEST_TEAMMATE_TOKEN to the mailbox owner's token.")
        teammate = try TestServer(token: token)

        let accounts = try XCTUnwrap(try api.session()["accounts"] as? [String: [String: Any]])
        account = try XCTUnwrap(accounts.first { $0.value["name"] as? String == "Support" }?.key)
        let folders = try teammate.call("Mailbox/get", ["accountId": account], using: [mail])
        let folder = { (role: String) in
            try XCTUnwrap(
                (folders["list"] as? [[String: Any]])?.first { $0["role"] as? String == role }?[
                    "id"] as? String, "Support has no \(role).")
        }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let messageID = "\(UUID().uuidString)@plmail.test"
        let email = try teammate.deliver(
            """
            From: Tom Brandt <billing@brandt-gmbh.example>
            To: Support <support@plmail.test>
            Subject: \(subject)
            Message-ID: <\(messageID)>
            Date: \(date.string(from: .now))
            Content-Type: text/plain; charset=utf-8

            How deep is the shelf?
            """, to: try folder("inbox"), of: account)
        made = [email]
        let got = try api.call(
            "Email/get", ["accountId": account, "ids": [email], "properties": ["threadId"]],
            using: [mail])
        thread = try XCTUnwrap((got["list"] as? [[String: Any]])?.first?["threadId"] as? String)
        try patch(["assigneeId": NSNull(), "presence": NSNull()])
        made.append(try startDraft(answering: messageID, in: try folder("drafts")))
        try api.call(
            "SharedMailbox/set", ["update": [account: ["unifiedInboxId": "1"]]],
            using: ["urn:plmail:params:jmap:shared-mailbox"])
    }

    override func tearDownWithError() throws {
        guard made.isEmpty == false else { return }
        try teammate.call(
            "Email/set", ["accountId": account, "destroy": made], using: [mail])
    }

    func testTheOtherPersonIsSeenAndGivenTheConversation() throws {
        try signIn()
        scrollToRow(subject).tap()
        // Once it is open: a beat holds for 25 seconds, less than signing in
        // can take.
        try patch(["presence": "replying"])

        XCTAssertTrue(
            app.staticTexts[
                "Sam is writing a reply right now. Check before you answer too."
            ].waitForExistence(timeout: timeout), "The other person is not shown.")

        XCTAssertTrue(
            app.staticTexts
                .matching(NSPredicate(format: "label BEGINSWITH 'Started by'")).firstMatch
                .waitForExistence(timeout: 10),
            "The draft does not say who started it.")

        let assignee = app.buttons["assignee"]
        XCTAssertEqual(assignee.label, "Assign")
        assignee.tap()
        app.buttons["Sam Owner"].tap()
        XCTAssertTrue(
            app.buttons["Assigned to Sam Owner"].waitForExistence(timeout: 10),
            "It is not given to them.")
        attach("reader")
        XCTAssertEqual(try state()["assigneeId"] as? String, try ownerID())
        XCTAssertEqual(try others(), ["reading"], "They were not told somebody is reading.")

        app.buttons["Reply"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10), "No composer.")
        try wait("told about the reply") { try others() == ["replying"] }
        app.buttons["Cancel"].tap()
        let discard = app.buttons["Delete Draft"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }
        try wait("told the reply is off") { try others() == ["reading"] }

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let row = scrollToRow(subject)
        XCTAssertTrue(row.label.contains("Assigned to Sam Owner"), row.label)
        attach("row")
        try wait("told that everybody left") { try others().isEmpty }

        // Taken back by the other person: only the Thread changes, no mail.
        // Given to somebody first, in the same request: the server saves an
        // assignment's change record with the write that follows it.
        try teammate.calls(
            [try userID(), nil].map { person in
                (
                    "Thread/set",
                    [
                        "accountId": account,
                        "update": [thread: ["assigneeId": person ?? NSNull()]],
                    ]
                )
            }, using: [mail])
        let gone = expectation(
            for: NSPredicate(format: "NOT (label CONTAINS 'Assigned to')"), evaluatedWith: row)
        wait(for: [gone], timeout: timeout)
    }

    // MARK: - The second person

    private func patch(_ patch: [String: Any]) throws {
        let answer = try teammate.call(
            "Thread/set", ["accountId": account, "update": [thread: patch]], using: [mail])
        XCTAssertNil((answer["notUpdated"] as? [String: Any])?[thread], "\(answer)")
    }

    /// An answer begun and not sent. By the user, a member: the server records
    /// no writer for what the owner writes.
    private func startDraft(answering messageID: String, in drafts: String) throws -> String {
        let answer = try TestServer().call(
            "Email/set",
            [
                "accountId": account,
                "create": [
                    "d": [
                        "mailboxIds": [drafts: true], "keywords": ["$draft": true],
                        "from": [["email": "support@plmail.test"]],
                        "to": [["email": "billing@brandt-gmbh.example"]],
                        "subject": "Re: \(subject)",
                        "inReplyTo": [messageID], "references": [messageID],
                        "bodyValues": ["b": ["value": "One moment."]],
                        "textBody": [["partId": "b", "type": "text/plain"]],
                    ] as [String: Any]
                ],
            ], using: [mail])
        let created = (answer["created"] as? [String: [String: Any]])?["d"]
        return try XCTUnwrap(created?["id"] as? String, "Not created: \(answer)")
    }

    private func state() throws -> [String: Any] {
        let answer = try teammate.call(
            "Thread/get", ["accountId": account, "ids": [thread]], using: [mail])
        return try XCTUnwrap((answer["list"] as? [[String: Any]])?.first)
    }

    private func others() throws -> [String] {
        (try state()["presence"] as? [[String: Any]] ?? []).compactMap { $0["state"] as? String }
    }

    /// The owner is the first of the mailbox's people, the user the other one.
    private func ownerID() throws -> String? { try people().first }
    private func userID() throws -> String? { try people().last }

    private func people() throws -> [String] {
        let accounts = try TestServer().session()["accounts"] as? [String: [String: Any]]
        let capabilities = accounts?[account]?["accountCapabilities"] as? [String: Any]
        let shared = capabilities?["urn:plmail:params:jmap:shared-mailbox"] as? [String: Any]
        return (shared?["people"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    private func wait(_ what: String, until condition: () throws -> Bool) throws {
        let deadline = Date.now.addingTimeInterval(20)
        while try condition() == false {
            guard .now < deadline else { return XCTFail("The other person was not \(what).") }
            RunLoop.current.run(until: .now.addingTimeInterval(0.5))
        }
    }
}
