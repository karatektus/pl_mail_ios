import XCTest

/// The From menu (#21): one row per name, and an address typed at a catch-all
/// domain. Needs an account with both, which only the web's Settings →
/// Aliases can give it.
final class SenderSmokeTests: ServerTestCase {
    private var domain = ""
    private let mail = ["urn:ietf:params:jmap:mail"]

    override func prepareServer(_ api: TestServer) throws {
        let accounts = try api.session()["accounts"] as? [String: [String: Any]]
        let capabilities = accounts?["1"]?["accountCapabilities"] as? [String: [String: Any]]
        let domains = capabilities?[mail[0]]?["catchAllDomains"] as? [String] ?? []
        domain = try XCTUnwrap(domains.first ?? "")
        try XCTSkipIf(domain.isEmpty, "The test account has no catch-all domain.")
    }

    func testATypedAddressIsChosenAndTheDraftKeepsIt() throws {
        try signIn()
        app.buttons["New message"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: timeout))

        let from = app.buttons["compose-from"].firstMatch
        XCTAssertTrue(from.waitForExistence(timeout: timeout), "From is no menu.")
        from.tap()
        attach("from-menu")
        app.buttons["Another address at \(domain)"].firstMatch.tap()

        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: timeout), "No field to type the address in.")
        field.tap()
        field.typeText("orders")
        app.alerts.buttons["Use"].tapWhenStill()

        let chosen = expectation(
            for: NSPredicate(format: "value CONTAINS %@", "orders@\(domain)"),
            evaluatedWith: from)
        wait(for: [chosen], timeout: timeout)
        attach("typed")

        let subject = app.textFields.element(boundBy: 1)
        subject.tap()
        subject.typeText("From a typed address")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Save Draft"].firstMatch.tap()
        XCTAssertTrue(from.waitForNonExistence(timeout: timeout), "The composer stayed open.")

        let api = try TestServer()
        let found = try api.call(
            "Email/query", ["accountId": "1", "filter": ["subject": "From a typed address"]],
            using: mail)
        let ids = found["ids"] as? [String] ?? []
        let saved = try api.call(
            "Email/get", ["accountId": "1", "ids": ids, "properties": ["from"]], using: mail)
        try api.call("Email/set", ["accountId": "1", "destroy": ids], using: mail)
        let sender = ((saved["list"] as? [[String: Any]])?.first?["from"] as? [[String: Any]])?
            .first
        XCTAssertEqual(sender?["email"] as? String, "orders@\(domain)")
    }
}
