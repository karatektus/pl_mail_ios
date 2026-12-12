import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

@Suite("Contact cards")
struct ContactCardTests {
    private func card(_ json: String) throws -> ContactCard {
        let raw = try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))
        return ContactCard(raw: raw, accountID: AccountID("local"))
    }

    @Test("a card as the server returns it reads as a person")
    func reads() throws {
        let card = try card(
            """
            {"@type":"Card","version":"1.0","id":"1","addressBookIds":{"plmail":true},
             "name":{"components":[{"kind":"given","value":"Dana"},{"kind":"surname","value":"Whitfield"}],
                     "full":"Dana Whitfield"},
             "emails":{"e1":{"address":"second@x.org","pref":2},"e0":{"address":"dana@example.org","pref":1,
                       "contexts":{"work":true}}},
             "phones":{"p":{"number":"+49 30 1234","features":{"mobile":true}}},
             "organizations":{"o":{"name":"Whitfield & Co"}},
             "anniversaries":{"b":{"kind":"birth","date":{"@type":"PartialDate","year":1990,"month":4,"day":7}}},
             "media":{"m":{"kind":"photo","uri":"data:image/png;base64,iVBORw=="}}}
            """)

        #expect(card.displayName == "Dana Whitfield")
        #expect(card.addressBookID == "plmail")
        #expect(card.emails.map(\.value) == ["dana@example.org", "second@x.org"])
        #expect(card.emails.first?.label == .work)
        #expect(card.phones.first?.label == .mobile)
        #expect(card.company == "Whitfield & Co")
        #expect(card.birthday == "1990-04-07")
        #expect(card.photo == Data(base64Encoded: "iVBORw=="))
        #expect(card.matches("whitf") && card.matches("1234") && card.matches("nobody") == false)
    }

    @Test("a draft writes back what it was read from")
    func roundTrip() throws {
        var draft = ContactDraft()
        draft.givenName = "Grace"
        draft.surname = "Hopper"
        draft.emails = [.init(value: "grace@e2e.test", label: .work)]
        draft.phones = [.init(value: "555 0100", label: .mobile)]
        draft.birthday = "1906-12-09"
        draft.addresses = [
            .init(label: .home, street: "1 Navy Way", locality: "Arlington", postcode: "22201")
        ]

        let written = ContactCard(
            raw: draft.newCard(addressBookID: "plmail"), accountID: AccountID("local"))
        #expect(written.displayName == "Grace Hopper")
        #expect(written.addressBookID == "plmail")
        #expect(ContactDraft(written) == draft)
    }

    @Test("a cleared field is removed, not left as it was")
    func cleared() {
        var draft = ContactDraft()
        draft.givenName = "X"
        #expect(draft.properties["organizations"] == .null)
        #expect(draft.properties["emails"] == .null)
        #expect(draft.newCard(addressBookID: "b")["organizations"] == nil)
    }
}
