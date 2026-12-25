import XCTest

/// The assistant against a real server (#25): a conversation is summarised, a
/// message translated and back, and a draft rewritten and put back.
///
/// Needs the server's assistant switched on, with something that answers as
/// its model; skipped without.
final class AssistantSmokeTests: ServerTestCase {
    private func requireAssistant() throws {
        let capabilities = try TestServer().session()["capabilities"] as? [String: Any]
        let assistant = capabilities?["urn:plmail:params:jmap:ai"] as? [String: Any]
        let features = assistant?["features"] as? [String: Any]
        try XCTSkipIf(
            features?["summary"] == nil || features?["translation"] == nil
                || features?["writing"] == nil,
            "The server's assistant is not switched on.")
    }

    func testAConversationIsSummarisedAndAMessageTranslated() throws {
        try requireAssistant()
        let subject = "Un meuble \(Int.random(in: 1000...9999))"
        let first = "\(UUID().uuidString)@plmail.test"
        try deliver(subject, id: first, text: "L'étagère arrive lundi.")
        try deliver(
            "Re: \(subject)", id: "\(UUID().uuidString)@plmail.test", answering: first,
            text: "Quelqu'un doit ouvrir.")
        try signIn()
        XCTAssertTrue(row(subject).waitForExistence(timeout: timeout))
        row(subject).tap()

        // Stopped, there is an offer again and nothing else.
        let offer = app.buttons["summarise"]
        XCTAssertTrue(offer.waitForExistence(timeout: timeout), "No summary is offered.")
        offer.tap()
        let stop = app.buttons["summary-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        attach("summarising")
        stop.tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 10))

        offer.tap()
        XCTAssertTrue(
            app.buttons["Summarise again"].waitForExistence(timeout: timeout),
            "The summary was never finished.")
        XCTAssertTrue(app.staticTexts["summary-text"].exists)
        attach("summary")

        app.buttons["translation-show"].firstMatch.tap()
        let translated = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Translated from French by AI'")
        ).firstMatch
        XCTAssertTrue(translated.waitForExistence(timeout: timeout), "It was not translated.")
        attach("translation")
        app.buttons["translation-original"].firstMatch.tap()
        XCTAssertTrue(translated.waitForNonExistence(timeout: 10))

        // The server kept the summary: opened again, it is there unasked.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row(subject).waitForExistence(timeout: timeout))
        row(subject).tap()
        XCTAssertTrue(app.staticTexts["summary-text"].waitForExistence(timeout: timeout))
    }

    func testADraftIsRewrittenAndPutBack() throws {
        try requireAssistant()
        try signIn()
        app.buttons["New message"].firstMatch.tap()
        let body = app.textViews.firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: timeout))
        body.tap()
        body.typeText("shelf comes monday")

        let help = app.buttons["compose-help"]
        XCTAssertTrue(help.waitForExistence(timeout: timeout), "No help is offered.")
        help.tap()
        app.buttons["writing-task-formal"].tap()
        let accept = app.buttons["writing-accept"]
        XCTAssertTrue(accept.waitForExistence(timeout: timeout), "Nothing was suggested.")
        attach("suggestion")
        accept.tap()

        XCTAssertTrue(wait(for: body, toStartWith: "Dear Tom"), "The text was not replaced.")
        attach("rewritten")
        app.buttons["compose-undo-rewrite"].tap()
        XCTAssertTrue(
            wait(for: body, toStartWith: "shelf comes monday"), "The text did not come back.")

        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Delete Draft"].firstMatch.tap()
    }

    private func wait(for field: XCUIElement, toStartWith text: String) -> Bool {
        let deadline = Date.now.addingTimeInterval(10)
        while Date.now < deadline {
            if (field.value as? String)?.hasPrefix(text) == true { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    private func deliver(
        _ subject: String, id: String, answering: String? = nil, text: String
    ) throws {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let reply = answering.map { "In-Reply-To: <\($0)>\nReferences: <\($0)>\n" } ?? ""
        try TestServer().deliver(
            """
            From: Tom Brandt <tom@example.org>
            To: mailbox@e2e.test
            Subject: \(subject)
            Message-ID: <\(id)>
            \(reply)Date: \(date.string(from: .now))
            Content-Type: text/plain; charset=utf-8

            \(text)
            """)
    }
}
