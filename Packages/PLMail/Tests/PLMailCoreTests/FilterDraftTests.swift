import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

@Suite("Filter drafts")
struct FilterDraftTests {
    private func rule(_ conditions: JSONValue) -> MailRule {
        MailRule(id: "1", name: "R", conditions: conditions, actions: [.init(type: "star")])
    }

    @Test("all-or-any of simple conditions is editable and written back the same")
    func roundTrip() {
        let tree: JSONValue = .object([
            "operator": .string("OR"),
            "conditions": .array([
                .object(["fromDomain": .string("shop.example")]),
                .object(["hasAttachment": .bool(true)]),
            ]),
        ])
        let draft = FilterDraft(rule(tree))
        #expect(draft.conditionsAreEditable)
        #expect(draft.match == .any)
        #expect(draft.conditions.map(\.field) == [.fromDomain, .hasAttachment])
        #expect(draft.conditionsJSON == tree)
    }

    @Test("none is every message; one is written without an operator")
    func shapes() {
        var draft = FilterDraft(rule(.object([:])))
        #expect(draft.conditions.isEmpty)
        #expect(draft.conditionsJSON == .object([:]))
        draft.conditions = [.init(field: .subject, value: " Invoice ")]
        #expect(draft.conditionsJSON == .object(["subject": .string("Invoice")]))
    }

    @Test("a tree the editor cannot show is kept exactly")
    func keepsWhatItCannotShow() {
        let tree: JSONValue = .object([
            "operator": .string("NOT"),
            "conditions": .array([.object(["from": .string("x")])]),
        ])
        var draft = FilterDraft(rule(tree))
        #expect(draft.conditionsAreEditable == false)
        draft.name = "Renamed"
        #expect(draft.properties["conditions"] == tree)
        #expect(draft.isSavable)
    }

    @Test("not savable without a name, a picked label or condition text")
    func savable() {
        var draft = FilterDraft()
        draft.name = "Receipts"
        #expect(draft.isSavable == false, "Apply label without a label")
        draft.actions = [.init(type: "applyLabel", mailboxId: "12")]
        #expect(draft.isSavable)
        draft.conditions = [.init(field: .from)]
        #expect(draft.isSavable == false, "blank condition")
        draft.conditions = [.init(field: .from, value: "shop")]
        #expect(draft.properties["accountId"] == .null)
        #expect(draft.isSavable)
    }
}
