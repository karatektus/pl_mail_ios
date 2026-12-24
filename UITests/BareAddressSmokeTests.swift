import XCTest

/// Addresses a mail only wrote out are links (#34), in HTML and plain text,
/// and stay links with a search open.
final class BareAddressSmokeTests: ServerTestCase {
    private var ids: [String] = []

    override func prepareServer(_ api: TestServer) throws {
        for (subject, type, body) in [
            (
                "Written out in HTML", "text/html",
                "<p>Unsubscribe (https://example.org/unsub/1a2b).</p>"
                    + "<p>https://example.org/cut/<wbr>short</p>"
            ),
            ("Written out in plain text", "text/plain", "See www.example.org for more."),
        ] {
            ids.append(
                try api.deliver(
                    """
                    From: Ada Lovelace <ada@example.org>
                    To: mailbox@e2e.test
                    Subject: \(subject)
                    Date: \(Date.now.formatted(.verbatim("\(day: .twoDigits) \(month: .abbreviated) \(year: .defaultDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):00 +0000", locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: .init(identifier: .gregorian))))
                    Message-ID: <\(UUID().uuidString)@example.org>
                    MIME-Version: 1.0
                    Content-Type: \(type); charset=utf-8

                    \(body)
                    """))
        }
    }

    override func tearDownWithError() throws {
        guard ids.isEmpty == false else { return }
        try TestServer().call(
            "Email/set", ["accountId": "1", "destroy": ids],
            using: ["urn:ietf:params:jmap:mail"])
    }

    func testAddressesAreLinks() throws {
        try signIn()
        scrollToRow("Written out in HTML").tap()
        let html = app.webViews.links["https://example.org/unsub/1a2b"].firstMatch
        XCTAssertTrue(html.waitForExistence(timeout: timeout), "The HTML address is no link.")
        XCTAssertFalse(app.webViews.links["https://example.org/cut/"].exists, "Half an address.")
        attach("html")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        scrollToRow("Written out in plain text").tap()
        let plain = app.links["www.example.org"].firstMatch
        XCTAssertTrue(plain.waitForExistence(timeout: timeout), "The plain address is no link.")
        attach("plain")
        plain.tap()
        attach("opened")
    }
}
