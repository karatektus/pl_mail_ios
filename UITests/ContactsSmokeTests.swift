import XCTest

/// Contacts against a real server (Android #117): the sidebar opens the
/// user's address books, a new contact is written there, opens on its own
/// page, and is deleted again.
final class ContactsSmokeTests: ServerTestCase {
    override func prepareServer(_ api: TestServer) throws {
        try api.replace(
            "ContactCard", titled: { ($0["name"] as? [String: Any])?["full"] as? String },
            "Grace Hopper", using: "urn:ietf:params:jmap:contacts",
            with: [
                "@type": "Card", "version": "1.0", "addressBookIds": ["plmail": true],
                "name": [
                    "full": "Grace Hopper", "isOrdered": true,
                    "components": [
                        ["kind": "given", "value": "Grace"],
                        ["kind": "surname", "value": "Hopper"],
                    ],
                ],
            ])
    }

    func testAContactIsListedWrittenOpenedAndDeleted() throws {
        try signIn()
        XCTAssertTrue(
            app.collectionViews.firstMatch.waitForExistence(timeout: timeout),
            "The list never appeared.")

        let back = app.buttons["BackButton"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        let row = app.buttons["Contacts"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "No Contacts in the sidebar.")
        row.tap()

        XCTAssertTrue(
            app.staticTexts["Grace Hopper"].waitForExistence(timeout: timeout),
            "The seeded contact is not listed.")
        attach("list")

        app.buttons["contacts-new"].tap()
        let given = app.textFields["contact-given"]
        XCTAssertTrue(given.waitForExistence(timeout: timeout), "The editor did not open.")
        given.tap()
        given.typeText("Ada")
        app.textFields["contact-surname"].tap()
        app.textFields["contact-surname"].typeText("Lovelace")
        app.buttons["contact-add-email"].tap()
        let email = app.textFields["contact-email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("ada@engine.test")
        attach("editor")
        app.buttons["contact-save"].tap()

        let created = app.staticTexts["Ada Lovelace"]
        XCTAssertTrue(created.waitForExistence(timeout: timeout), "The new contact is not listed.")
        created.tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'ada@engine.test'")).firstMatch
                .waitForExistence(timeout: timeout),
            "The contact's page does not show the address.")
        attach("detail")

        app.buttons["Delete contact"].firstMatch.tap()
        let confirm = app.buttons.matching(identifier: "Delete contact").element(boundBy: 1)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "No confirmation.")
        confirm.tap()
        XCTAssertTrue(
            created.waitForNonExistence(timeout: timeout), "The deleted contact is still listed.")
    }
}
