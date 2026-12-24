import XCTest

/// A send is held for the person's own undo time, and Undo opens it again
/// (#26).
final class UndoSendSmokeTests: ServerTestCase {
    override func prepareServer(_ api: TestServer) throws {
        try api.preferences(["undoSendSeconds": 30])
    }

    override func tearDownWithError() throws {
        try? TestServer().preferences(["undoSendSeconds": 10])
    }

    func testUndoOpensTheMessageAgain() throws {
        try signIn()

        app.buttons["New message"].firstMatch.tap()
        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: timeout), "No composer.")
        let to = app.textFields.element(boundBy: 0)
        to.tap()
        // Someone without a key, so the send is not one that waits for them.
        to.typeText("support@plmail.test\n")
        allowContactsIfAsked()
        let subjectField = app.textFields.element(boundBy: 1)
        subjectField.tap()
        subjectField.typeText("Called back")
        send.tap()

        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: timeout), "No Undo after sending.")
        attach("undo")
        undo.tap()

        let subject = app.textFields.matching(
            NSPredicate(format: "value == %@", "Called back")
        ).firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: timeout), "The message did not come back.")
        attach("reopened")
    }
}
