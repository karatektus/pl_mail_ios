import XCTest

/// Connected services against a real server (#38): files are attached from a
/// cloud and a photo library, and an attachment is saved to a folder and an
/// album.
///
/// Needs two connections on the server, a Nextcloud called "My cloud" with a
/// `notes.txt`, a `Documents/Lease.pdf` and a `Scans` folder, and an Immich
/// called "Photo library" with an album "Harz"; skipped without.
final class ConnectionsSmokeTests: ServerTestCase {
    private let subject = "Receipt \(Int.random(in: 1000...9999))"

    override func prepareServer(_ api: TestServer) throws {
        let list =
            try api.call(
                "Integration/get", ["ids": NSNull()],
                using: ["urn:plmail:params:jmap:integrations"])["list"] as? [[String: Any]]
        let names = Set((list ?? []).compactMap { $0["name"] as? String })
        try XCTSkipUnless(
            names.isSuperset(of: ["My cloud", "Photo library"]), "Nothing is connected.")
        try api.deliver(
            """
            From: Ada <ada@example.org>
            To: mailbox@e2e.test
            Subject: \(subject)
            Message-ID: <\(UUID().uuidString)@example.org>
            MIME-Version: 1.0
            Content-Type: multipart/mixed; boundary=cut

            --cut
            Content-Type: text/plain

            The receipt.
            --cut
            Content-Type: image/png; name="receipt.png"
            Content-Disposition: attachment; filename="receipt.png"
            Content-Transfer-Encoding: base64

            iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==
            --cut--

            """)
    }

    func testFilesAreAttachedFromACloudAndAPhotoLibrary() throws {
        try signIn()
        app.buttons["New message"].firstMatch.tap()
        openAttachMenu(choosing: "From My cloud")

        let notes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'notes.txt'"))
            .firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: timeout), "The cloud was not listed.")
        notes.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Documents'")).firstMatch.tap()
        let lease = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lease.pdf'"))
            .firstMatch
        XCTAssertTrue(lease.waitForExistence(timeout: timeout))
        lease.tap()
        attach("cloud")
        app.buttons["connection-attach"].tap()
        XCTAssertTrue(app.buttons["Attach"].waitForExistence(timeout: timeout))
        app.swipeUp()
        XCTAssertTrue(
            app.staticTexts["Lease.pdf"].waitForExistence(timeout: timeout), "Not attached.")
        XCTAssertTrue(app.staticTexts["notes.txt"].exists, "The other folder's file is missing.")

        openAttachMenu(choosing: "From Photo library")
        let photo = app.buttons["IMG_4000.png"]
        XCTAssertTrue(photo.waitForExistence(timeout: timeout), "The library was not listed.")
        Thread.sleep(forTimeInterval: 2)
        photo.tap()
        app.buttons["IMG_3999.png"].tap()
        attach("photos")
        app.buttons["Albums"].tap()
        let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Harz'")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: timeout))
        attach("albums")
        app.buttons["People"].tap()
        XCTAssertTrue(app.buttons["Ada"].waitForExistence(timeout: timeout))
        Thread.sleep(forTimeInterval: 1)
        attach("people")
        app.buttons["connection-attach"].tap()
        XCTAssertTrue(app.staticTexts["IMG_4000.png"].waitForExistence(timeout: timeout))
        attach("attached")
    }

    func testAnAttachmentIsSavedToAFolderAndAnAlbum() throws {
        try signIn()
        XCTAssertTrue(row(subject).waitForExistence(timeout: timeout))
        row(subject).tap()
        saveMenu(choosing: "Save to My cloud…")
        let scans = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Scans'")).firstMatch
        if app.buttons["connection-back"].waitForExistence(timeout: 3) {
            app.buttons["My cloud"].tap()
        }
        XCTAssertTrue(scans.waitForExistence(timeout: timeout), "No folders to choose from.")
        attach("folders")
        scans.tap()
        XCTAssertTrue(app.buttons["connection-back"].waitForExistence(timeout: timeout))
        app.buttons["Save here"].tap()
        XCTAssertTrue(app.staticTexts["Saved to My cloud."].waitForExistence(timeout: timeout))

        saveMenu(choosing: "Save to Photo library…")
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Harz'")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: timeout), "No albums to choose from.")
        attach("choose-album")
        album.tap()
        XCTAssertTrue(
            app.staticTexts["Saved to Photo library."].waitForExistence(timeout: timeout))
        attach("saved")
    }

    private func openAttachMenu(choosing item: String) {
        let menu = app.buttons["Attach"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: timeout))
        // The connections are read as the composer opens.
        for _ in 0..<5 {
            menu.tap()
            if app.buttons[item].waitForExistence(timeout: 2) { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        app.buttons[item].tap()
    }

    private func saveMenu(choosing item: String) {
        let menu = app.buttons["Actions for this attachment"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: timeout), "The attachment is not shown.")
        menu.tap()
        XCTAssertTrue(app.buttons[item].waitForExistence(timeout: timeout), "Not offered.")
        app.buttons[item].tap()
    }
}
