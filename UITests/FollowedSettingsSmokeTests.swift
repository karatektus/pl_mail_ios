import XCTest

/// The settings the app used to show and not follow (#36).
final class FollowedSettingsSmokeTests: ServerTestCase {
    private let folders = ["sent", "drafts", "snoozed", "archive", "spam", "trash"]
    private let stamp = String(UUID().uuidString.prefix(4))

    private let mail = ["urn:ietf:params:jmap:mail"]

    /// Out of the way, so what stands beside what is this run's alone.
    private func binMessages(_ api: TestServer) throws {
        let found = try api.call(
            "Email/query",
            ["accountId": "1", "filter": ["inMailbox": "1", "from": "ada@example.org"]],
            using: mail)
        let ids = found["ids"] as? [String] ?? []
        guard ids.isEmpty == false else { return }
        try api.call("Email/set", ["accountId": "1", "destroy": ids], using: mail)
    }

    override func prepareServer(_ api: TestServer) throws {
        try binMessages(api)
        for (age, name) in [(3, "First"), (2, "Second"), (1, "Third")] {
            try api.deliver(message("\(name) \(stamp)", minutesAgo: age))
        }
        try set(["autoAdvance": "next", "clock": "12", "sidebarMore.trash": true], api)
        for folder in folders where folder != "trash" {
            try set(["sidebarMore.\(folder)": false], api)
        }
        try api.preferences([
            "messageList": ["attachments": "chips", "replied": true, "sender": "latest"]
        ])
    }

    override func tearDownWithError() throws {
        guard let api = try? TestServer() else { return }
        try binMessages(api)
        try set(["autoAdvance": "list", "clock": NSNull()], api)
        for folder in ["snoozed", "archive", "spam", "trash"] {
            try set(["sidebarMore.\(folder)": true], api)
        }
        try api.preferences([
            "messageList": ["attachments": "icon", "replied": false, "sender": "everyone"]
        ])
    }

    private func set(_ values: [String: Any], _ api: TestServer) throws {
        for (id, value) in values {
            let result = try api.call(
                "UserSettings/set", ["update": [id: ["value": value]]],
                using: ["urn:ietf:params:jmap:usersettings"])
            let refused = result["notUpdated"] as? [String: Any] ?? [:]
            XCTAssertTrue(refused.isEmpty, "\(id): \(result)")
        }
    }

    private func message(_ subject: String, minutesAgo: Int) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let date = format.string(from: .now.addingTimeInterval(TimeInterval(-60 * minutesAgo)))
        let files = ["minutes.txt", "budget overview.csv", "photo list.txt"].map {
            """
            --b
            Content-Type: text/plain; name="\($0)"
            Content-Disposition: attachment; filename="\($0)"

            contents

            """
        }.joined()

        return """
            From: Ada <ada@example.org>
            To: mailbox@e2e.test
            Subject: \(subject)
            Date: \(date)
            Message-ID: <\(UUID().uuidString)@example.org>
            MIME-Version: 1.0
            Content-Type: multipart/mixed; boundary=b

            --b
            Content-Type: text/plain

            Body of \(subject)

            \(files)--b--
            """
    }

    func testArchivingOpensTheNextOneAndTheListAfterTheLast() throws {
        try signIn()
        let second = scrollToRow("Second \(stamp)")
        sleep(3)
        attach("list")
        XCTAssertTrue(
            second.label.lowercased().contains("m"), "No 12-hour time in \(second.label)")
        second.tap()

        XCTAssertTrue(app.staticTexts["Second \(stamp)"].waitForExistence(timeout: timeout))
        attach("reader")
        app.buttons["Archive"].firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts["First \(stamp)"].waitForExistence(timeout: timeout),
            "The one below did not open.")
        sleep(1)
        attach("next")

        // Back leads to the list, not to the conversation that has gone.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row("Third \(stamp)").waitForExistence(timeout: timeout))
        XCTAssertFalse(row("Second \(stamp)").exists)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let more = app.buttons["sidebar-more"]
        XCTAssertTrue(more.waitForExistence(timeout: timeout), "No More in the sidebar.")
        XCTAssertFalse(app.staticTexts["Trash"].exists)
        XCTAssertTrue(app.staticTexts["Archive"].exists)
        attach("sidebar")
        more.tap()
        XCTAssertTrue(app.staticTexts["Trash"].waitForExistence(timeout: timeout))
        attach("sidebar-more")
    }
}
