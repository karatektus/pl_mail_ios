import XCTest

/// A reply left unsent in a conversation (#23): the row says **Draft**, opens
/// the conversation rather than the composer, and the draft's card has Edit
/// and Delete on it. Also that the row keeps the subject the conversation
/// started with (#24).
final class DraftMarkSmokeTests: ServerTestCase {
    private let mail = ["urn:ietf:params:jmap:mail"]

    override func prepareServer(_ api: TestServer) throws {
        try leaveAReplyUnsent(api)
    }

    func testADraftIsMarkedAndCanBeEditedAndDeleted() throws {
        try signIn()

        let row = scrollToRow("E2E Conversation")
        XCTAssertTrue(row.label.contains("Holds a draft"), "No draft mark: \(row.label)")
        XCTAssertTrue(row.label.contains("From Ada Lovelace, "), "Not everyone: \(row.label)")
        XCTAssertFalse(row.label.contains("Re: E2E"), "Renamed by a reply: \(row.label)")
        attach("row")
        row.tap()

        let edit = app.buttons["draft-edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: timeout), "The draft's card has no Edit.")
        attach("card")
        edit.tap()

        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: timeout), "Edit did not open the composer.")
        attach("composer")
        app.buttons["Cancel"].firstMatch.tap()
        let keep = app.buttons["Save Draft"].firstMatch
        if keep.waitForExistence(timeout: 3) { keep.tap() }
        XCTAssertTrue(send.waitForNonExistence(timeout: timeout), "The composer stayed open.")

        let delete = app.buttons["draft-delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: timeout), "The draft's card has no Delete.")
        delete.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: timeout), "The draft is still there.")
        XCTAssertTrue(
            app.buttons["Reply"].firstMatch.exists, "Deleting the draft closed the conversation.")
        attach("deleted")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "The row went with the draft.")
        XCTAssertFalse(row.label.contains("Holds a draft"), "Still marked: \(row.label)")
    }

    // MARK: - The server's side

    private func leaveAReplyUnsent(_ api: TestServer) throws {
        let boxes = try api.call("Mailbox/get", ["accountId": "1"], using: mail)
        let drafts = try XCTUnwrap(
            (boxes["list"] as? [[String: Any]])?.first { $0["role"] as? String == "drafts" }?["id"]
                as? String)
        // What an earlier run was interrupted over.
        let stale = try api.call(
            "Email/query", ["accountId": "1", "filter": ["inMailbox": drafts]], using: mail)
        try api.call(
            "Email/set", ["accountId": "1", "destroy": stale["ids"] as? [String] ?? []],
            using: mail)

        let found = try api.call(
            "Email/query", ["accountId": "1", "filter": ["subject": "E2E Conversation"]],
            using: mail)
        let ids = try XCTUnwrap(found["ids"] as? [String])
        let answered = try api.call(
            "Email/get",
            ["accountId": "1", "ids": ids, "properties": ["id", "messageId", "keywords"]],
            using: mail)
        let messageID = try XCTUnwrap(
            (answered["list"] as? [[String: Any]])?.lazy.compactMap {
                ($0["messageId"] as? [String])?.first
            }.first)

        let made = try api.call(
            "Email/set",
            [
                "accountId": "1",
                "create": [
                    "d": [
                        "mailboxIds": [drafts: true],
                        "keywords": ["$draft": true, "$seen": true],
                        "from": [["email": "mailbox@e2e.test"]],
                        "to": [["email": "ada@e2e.test"]],
                        "subject": "Re: E2E Conversation",
                        "inReplyTo": [messageID], "references": [messageID],
                        "bodyValues": ["t": ["value": "Not sent yet"]],
                        "textBody": [["partId": "t", "type": "text/plain"]],
                    ]
                ],
            ], using: mail)
        XCTAssertNotNil(made["created"] as? [String: Any], "No draft: \(made)")
    }
}
