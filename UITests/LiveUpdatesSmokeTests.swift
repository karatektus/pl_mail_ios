import XCTest

/// Mail that arrives while the list is on screen is simply there: nobody
/// pulls, nobody changes lists. Before and after the app was put away.
final class LiveUpdatesSmokeTests: ServerTestCase {
    func testMailAppearsByItself() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.buttons.firstMatch.waitForExistence(timeout: timeout))

        try arrives("Live \(Int.random(in: 1000...9999))")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        let missed = "Meanwhile \(Int.random(in: 1000...9999))"
        try deliver(missed)
        app.activate()
        XCTAssertTrue(
            row(missed).waitForExistence(timeout: timeout), "What came meanwhile is not there.")

        try arrives("Again \(Int.random(in: 1000...9999))")
    }

    private func arrives(_ subject: String) throws {
        try deliver(subject)
        XCTAssertTrue(row(subject).waitForExistence(timeout: timeout), "\(subject) never came.")
    }

    private func deliver(_ subject: String) throws {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        try TestServer().deliver(
            """
            From: Lina Park <lina@example.org>
            To: mailbox@e2e.test
            Subject: \(subject)
            Message-ID: <\(UUID().uuidString)@plmail.test>
            Date: \(date.string(from: .now))
            Content-Type: text/plain; charset=utf-8

            Just arrived.
            """)
    }
}
