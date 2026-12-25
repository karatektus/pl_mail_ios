import XCTest

/// Where answers go (#33): a default per address, filled in while writing and
/// swapped with From, and kept by the draft.
final class ReplyToSmokeTests: ServerTestCase {
    private let mail = ["urn:ietf:params:jmap:mail"]
    private let submission = ["urn:ietf:params:jmap:submission"]
    private let subject = "Answers elsewhere"

    override func prepareServer(_ api: TestServer) throws {
        try reset(api)
    }

    override func tearDownWithError() throws {
        guard let api = try? TestServer() else { return }
        try reset(api)
    }

    private func reset(_ api: TestServer) throws {
        try api.call(
            "Identity/set",
            [
                "accountId": "1",
                "update": ["1": ["replyToInherited": true, "bccInherited": true]],
            ],
            using: submission)
        let ids = try drafts(api)
        guard ids.isEmpty == false else { return }
        try api.call("Email/set", ["accountId": "1", "destroy": ids], using: mail)
    }

    private func drafts(_ api: TestServer) throws -> [String] {
        let found = try api.call(
            "Email/query", ["accountId": "1", "filter": ["subject": subject]], using: mail)

        return found["ids"] as? [String] ?? []
    }

    func testADefaultIsSetFilledInAndKept() throws {
        try signIn()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Settings"].firstMatch.tap()
        let addresses = app.buttons["Sending addresses"].firstMatch
        for _ in 0..<6 where addresses.isHittable == false { app.swipeUp() }
        addresses.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "E2E Mailbox"))
            .firstMatch.tap()

        let source = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reply-To"))
            .firstMatch
        for _ in 0..<4 where source.isHittable == false { app.swipeUp() }
        source.tap()
        app.buttons["Its own list"].firstMatch.tap()
        let field = app.textFields["Add an address…"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: timeout), "No list to add an address to.")
        for _ in 0..<4 where field.isHittable == false { app.swipeUp() }
        field.tap()
        field.typeText("office@example.org")
        attach("reply-to-settings")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: timeout), "The list was not saved.")

        // A fresh start signs out, so what the composer fills in is the
        // server's word and not what this screen left behind.
        app.terminate()
        app.launch()
        try signIn()
        app.buttons["New message"].firstMatch.tap()
        let chip = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "office@example.org")
        ).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: timeout), "The default was not filled in.")
        attach("reply-to-composer")

        let subjectField = app.textFields.element(boundBy: 2)
        subjectField.tap()
        subjectField.typeText(subject)
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Save Draft"].firstMatch.tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: timeout), "The composer stayed open.")

        let api = try TestServer()
        let saved = try api.call(
            "Email/get",
            ["accountId": "1", "ids": try drafts(api), "properties": ["replyTo"]], using: mail)
        let kept = ((saved["list"] as? [[String: Any]])?.first?["replyTo"] as? [[String: Any]])?
            .first
        XCTAssertEqual(kept?["email"] as? String, "office@example.org")
    }

    func testTheRowOpensAndShowsWhereAnswersGo() throws {
        try signIn()
        app.buttons["New message"].firstMatch.tap()

        let open = app.buttons["compose-add-reply-to"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: timeout), "No way to set a Reply-To.")
        open.tap()
        let row = app.textFields["compose-reply-to"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "The row did not open.")
        XCTAssertEqual(row.placeholderValue, "mailbox@e2e.test")
        attach("reply-to-empty")
    }
}
