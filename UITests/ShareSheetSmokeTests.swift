import XCTest

/// Sharing photos from the Photos app into a message (#41).
///
/// Needs a build with the app group: `PLMAIL_ENTITLEMENTS` and
/// `PLMAIL_WIDGET_ENTITLEMENTS` as in the README. Without it plMail takes no
/// files and says so, and these skip. Photos is in the simulator's language, so its
/// buttons are looked for in two.
final class ShareSheetSmokeTests: ServerTestCase {
    private func button(_ labels: [String], in other: XCUIApplication) -> XCUIElement {
        other.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
    }

    private func sharePhotos(_ count: Int) throws {
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        // "What's new", on a simulator that never opened Photos.
        let go = button(["Continue", "Fortfahren"], in: photos)
        if go.waitForExistence(timeout: 4) { go.tap() }

        let select = button(["Select", "Auswählen"], in: photos)
        XCTAssertTrue(select.waitForExistence(timeout: timeout), "Photos never opened.")
        select.tap()
        let grid = photos.images.matching(identifier: "PXGGridLayout-Info")
        for index in 0..<count { grid.element(boundBy: index).tap() }
        button(["Share", "Teilen"], in: photos).tap()

        let tile = photos.cells["plMail"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: timeout), "plMail is not in the share sheet.")
        tile.tap()
        if app.wait(for: .runningForeground, timeout: 15) == false {
            let hasRefused = photos.staticTexts.matching(
                NSPredicate(format: "label CONTAINS 'Apple'")
            ).firstMatch.exists
            try XCTSkipIf(
                hasRefused,
                "This build has no app group.")
            XCTFail("The app was never opened.")
        }
    }

    private func assertPhotosAttached(_ count: Int, _ name: String) {
        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: timeout), "No composer opened.")
        app.swipeUp()
        let remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove'"))
        let all = expectation(
            for: NSPredicate(format: "count == %d", count), evaluatedWith: remove)
        wait(for: [all], timeout: timeout)
        attach(name)
    }

    func testPhotosSharedBeforeSigningInWaitForIt() throws {
        try sharePhotos(2)
        let notice = app.descendants(matching: .any)["share-waiting"].firstMatch
        let isSaid = notice.waitForExistence(timeout: timeout)
        attach("share-signed-out")
        XCTAssertTrue(isSaid, "Nothing says that the photos are waiting.")

        try signIn()
        assertPhotosAttached(2, "share-attached")
    }

    func testAMessageBeingWrittenIsLeftAlone() throws {
        try signIn()
        app.buttons["New message"].firstMatch.tap()
        let subject = app.textFields["Subject"]
        XCTAssertTrue(subject.waitForExistence(timeout: timeout))
        subject.tap()
        subject.typeText("Half written")

        try sharePhotos(1)
        let keep = app.alerts.buttons["Keep Writing"]
        XCTAssertTrue(keep.waitForExistence(timeout: timeout), "It was not asked.")
        attach("share-asked")
        keep.tap()
        XCTAssertEqual(subject.value as? String, "Half written")

        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Delete Draft"].firstMatch.tap()
        assertPhotosAttached(1, "share-after")
    }
}
