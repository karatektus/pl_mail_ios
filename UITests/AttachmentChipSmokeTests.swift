import XCTest

/// Files opened from their chips in the list (#43): a chip shows its own file,
/// "+N" every file of the conversation, and the mail stays unread.
final class AttachmentChipSmokeTests: ServerTestCase {
    private let subject = "Papers \(Int.random(in: 1000...9999))"

    override func prepareServer(_ api: TestServer) throws {
        try api.preferences(["messageList": ["attachments": "chips"]])
        let first = "<\(UUID().uuidString)@example.org>"
        try api.deliver(mail(id: first, files: ["plan.txt"]))
        try api.deliver(
            mail(
                id: "<\(UUID().uuidString)@example.org>", files: ["a.txt", "b.txt", "c.txt"],
                extra: ["In-Reply-To: \(first)", "References: \(first)"]))
    }

    override func tearDownWithError() throws {
        guard app != nil else { return }
        try TestServer().preferences(["messageList": ["attachments": "icon"]])
    }

    func testAChipOpensItsFileAndMoreOpensAll() throws {
        try signIn()
        let row = row(subject)
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "The mail is not listed.")
        // The names are known once the row's messages have been fetched.
        XCTAssertTrue(app.buttons["+1"].firstMatch.waitForExistence(timeout: timeout))
        attach("chips")
        XCTAssertTrue(row.label.contains("Unread"), row.label)

        app.buttons["a.txt"].firstMatch.tap()
        XCTAssertTrue(file("a.txt").waitForExistence(timeout: timeout), "No sheet.")
        attach("one-file")
        XCTAssertFalse(file("b.txt").exists, "Another file is shown too.")
        app.buttons["Done"].tap()

        XCTAssertTrue(row.waitForExistence(timeout: timeout))
        app.buttons["+1"].firstMatch.tap()
        for name in ["plan.txt", "a.txt", "b.txt", "c.txt"] {
            XCTAssertTrue(file(name).waitForExistence(timeout: timeout), "\(name) is missing.")
        }
        attach("all-files")
        app.buttons["Done"].tap()

        XCTAssertTrue(row.waitForExistence(timeout: timeout))
        XCTAssertTrue(row.label.contains("Unread"), "Looking at a file read the mail.")
    }

    /// A file in the sheet, which says its kind and size as well; the chip in
    /// the list is its name alone.
    private func file(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name),")).firstMatch
    }

    private func mail(id: String, files: [String], extra: [String] = []) -> String {
        var lines =
            [
                "From: Ada <ada@example.org>", "To: mailbox@e2e.test", "Subject: \(subject)",
                "Message-ID: \(id)", "MIME-Version: 1.0",
                "Content-Type: multipart/mixed; boundary=\"cut\"",
            ] + extra + ["", "--cut", "Content-Type: text/plain", "", "The papers."]
        for name in files {
            lines += [
                "--cut", "Content-Type: text/plain; name=\"\(name)\"",
                "Content-Disposition: attachment; filename=\"\(name)\"", "", "Contents of \(name)",
            ]
        }
        return (lines + ["--cut--", ""]).joined(separator: "\n")
    }
}
