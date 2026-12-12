import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

@Suite("Filter drafts")
struct FilterDraftTests {
    private func rule(_ conditions: JSONValue, ofMailbox: Bool = false) -> MailRule {
        MailRule(
            id: "1", name: "R", accountId: ofMailbox ? "7" : nil, ofMailbox: ofMailbox,
            conditions: conditions, actions: [.init(type: "star")])
    }

    @Test("any tree reads in and writes back the same, nesting, NOT and headers included")
    func roundTrip() {
        let tree: JSONValue = .object([
            "operator": .string("OR"),
            "conditions": .array([
                .object(["fromDomain": .string("shop.example")]),
                .object([
                    "operator": .string("NOT"),
                    "conditions": .array([
                        .object(["header": .array([.string("X-Priority"), .string("1")])]),
                        .object(["minSize": .int(1_048_576)]),
                    ]),
                ]),
            ]),
        ])
        let draft = FilterDraft(rule(tree))
        #expect(draft.root.op == .any)
        #expect(draft.root.children[1].op == FilterNode.Operator.none)
        #expect(draft.root.conditionCount == 3)
        #expect(draft.conditionsJSON == tree)
    }

    @Test("none is every message; a lone condition is written without a group")
    func shapes() {
        var draft = FilterDraft(rule(.object([:])))
        #expect(draft.root.children.isEmpty)
        #expect(draft.conditionsJSON == .object([:]))
        draft.root.children = [.condition("subject", .string("Invoice"))]
        #expect(draft.conditionsJSON == .object(["subject": .string("Invoice")]))
        #expect(
            FilterDraft(rule(.object(["subject": .string("Invoice")]))).root.children.count == 1)
    }

    @Test("a condition naming several properties reads as all of them")
    func severalProperties() {
        let draft = FilterDraft(
            rule(.object(["from": .string("a"), "subject": .string("b")])))
        #expect(draft.root.op == .all)
        #expect(draft.root.children.map(\.key) == ["from", "subject"])
    }

    @Test("ofMailbox goes with a create only; the text is sent as typed, for the server to judge")
    func properties() {
        var draft = FilterDraft(mailbox: "7")
        draft.name = " Queue "
        #expect(draft.properties(creating: true)["ofMailbox"] == .bool(true))
        #expect(draft.properties(creating: true)["accountId"] == .string("7"))
        #expect(draft.properties(creating: false)["ofMailbox"] == nil)
        #expect(draft.properties(creating: true)["name"] == .string(" Queue "))
        #expect(FilterDraft(rule(.object([:]), ofMailbox: true)).ofMailbox)
    }
}
