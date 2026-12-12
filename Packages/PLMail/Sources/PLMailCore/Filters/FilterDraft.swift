import Foundation
import JMAPKit

/// A filter as the app's editor shows it: a name, where it runs, a list of
/// conditions all or any of which must hold, and its actions.
///
/// The server's tree can say more than this — NOT, nesting, headers, sizes,
/// dates. A filter written that way on the web is still listed and can be
/// switched off, renamed, reordered and given other actions, but its
/// conditions are kept exactly as they are (``conditionsAreEditable`` false):
/// flattening them would change what it catches.
public struct FilterDraft: Hashable, Sendable {
    public enum Match: String, Hashable, Sendable, CaseIterable {
        case all = "AND"
        case any = "OR"
    }

    /// The conditions the editor offers.
    public enum Field: String, Hashable, Sendable, CaseIterable {
        case from, fromAddress, fromDomain, to, cc, subject, body, text, listId, filename
        case hasAttachment, hasLabel, notLabel

        /// Takes a Mailbox id rather than text.
        public var isMailbox: Bool { self == .hasLabel || self == .notLabel }
        /// Takes nothing: true is the only value the editor writes.
        public var isFlag: Bool { self == .hasAttachment }
    }

    public struct Condition: Hashable, Sendable, Identifiable {
        public let id = UUID()
        public var field: Field
        public var value: String

        public init(field: Field, value: String = "") {
            self.field = field
            self.value = value
        }

        public static func == (a: Condition, b: Condition) -> Bool {
            a.field == b.field && a.value == b.value
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(field)
            hasher.combine(value)
        }

        /// Ready to save: text that is not blank, a picked label.
        public var isComplete: Bool {
            field.isFlag || !value.trimmingCharacters(in: .whitespaces).isEmpty
        }

        var json: (String, JSONValue) {
            if field.isFlag { return (field.rawValue, .bool(true)) }
            return (field.rawValue, .string(value.trimmingCharacters(in: .whitespaces)))
        }
    }

    public var name = ""
    public var accountId: String?
    public var match = Match.all
    public var conditions: [Condition] = []
    public var actions: [MailRule.Action] = [MailRule.Action(type: "applyLabel")]
    public var isEnabled = true
    public var stopProcessing = false
    /// False when the stored tree is more than the editor can show.
    public private(set) var conditionsAreEditable = true
    /// The tree as stored, written back untouched when not editable.
    private var storedConditions: JSONValue = .object([:])

    public init() {}

    public init(_ rule: MailRule) {
        name = rule.name
        accountId = rule.accountId
        actions = rule.actions
        isEnabled = rule.isEnabled
        stopProcessing = rule.stopProcessing
        storedConditions = rule.conditions
        if let (match, conditions) = Self.flatten(rule.conditions) {
            self.match = match
            self.conditions = conditions
        } else {
            conditionsAreEditable = false
        }
    }

    /// The tree the server takes.
    public var conditionsJSON: JSONValue {
        guard conditionsAreEditable else { return storedConditions }
        let leaves = conditions.map { condition -> JSONValue in
            let (key, value) = condition.json
            return .object([key: value])
        }
        switch leaves.count {
        case 0: return .object([:])
        case 1: return leaves[0]
        default:
            return .object(["operator": .string(match.rawValue), "conditions": .array(leaves)])
        }
    }

    /// What a create sends; an update sends the same, which is the whole
    /// filter as the editor holds it.
    public var properties: [String: JSONValue] {
        [
            "name": .string(name.trimmingCharacters(in: .whitespaces)),
            "accountId": accountId.map(JSONValue.string) ?? .null,
            "conditions": conditionsJSON,
            "actions": .array(actions.map(\.json)),
            "isEnabled": .bool(isEnabled),
            "stopProcessing": .bool(stopProcessing),
        ]
    }

    /// Why it cannot be saved yet, or nil.
    public var isSavable: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !actions.isEmpty
            && actions.allSatisfy(Self.isComplete)
            && (!conditionsAreEditable || conditions.allSatisfy(\.isComplete))
    }

    public static func isComplete(_ action: MailRule.Action) -> Bool {
        switch action.type {
        case "applyLabel", "removeLabel", "moveToFolder": action.mailboxId != nil
        case "fileInCategory": action.inboxTabId != nil
        case "saveToIntegration": action.integrationId != nil
        default: true
        }
    }

    /// The tree as all-or-any of single conditions the editor knows, or nil.
    static func flatten(_ tree: JSONValue) -> (Match, [Condition])? {
        guard let object = tree.objectValue else { return nil }
        if object.isEmpty { return (.all, []) }
        if let op = object["operator"]?.stringValue {
            guard let match = Match(rawValue: op), object.count == 2,
                let children = object["conditions"]?.arrayValue
            else { return nil }
            var out: [Condition] = []
            for child in children {
                guard let leaf = child.objectValue, leaf.count == 1,
                    let condition = condition(leaf)
                else { return nil }
                out.append(condition)
            }
            return (match, out)
        }
        // One FilterCondition with several properties: all of them hold.
        var out: [Condition] = []
        for (key, value) in object.sorted(by: { $0.key < $1.key }) {
            guard let condition = condition([key: value]) else { return nil }
            out.append(condition)
        }
        return (.all, out)
    }

    private static func condition(_ leaf: [String: JSONValue]) -> Condition? {
        guard let (key, value) = leaf.first, let field = Field(rawValue: key) else { return nil }
        if field.isFlag { return value == .bool(true) ? Condition(field: field) : nil }
        guard let text = value.stringValue else { return nil }
        return Condition(field: field, value: text)
    }
}
