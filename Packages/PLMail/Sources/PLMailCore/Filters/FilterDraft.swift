import Foundation
import JMAPKit

/// One node of a filter's conditions: a group (all, any or none of its
/// children) or a single condition. Any tree the server stores reads into
/// this and writes back as the same tree; whether it is a valid filter is the
/// server's to say (``FilterRules/preview(_:)``), never this type's.
public struct FilterNode: Hashable, Sendable, Identifiable {
    public enum Operator: String, Hashable, Sendable, CaseIterable {
        case all = "AND"
        case any = "OR"
        case none = "NOT"
    }

    public var id = UUID()
    /// Set for a group; nil for a condition.
    public var op: Operator?
    public var children: [FilterNode] = []
    /// The condition's name, as the server spells it: `from`, `minSize`, …
    public var key = ""
    /// The condition's value exactly as it goes over the wire.
    public var value: JSONValue = .null

    public var isGroup: Bool { op != nil }

    public static func group(_ op: Operator, _ children: [FilterNode] = []) -> FilterNode {
        FilterNode(op: op, children: children)
    }

    public static func condition(_ key: String, _ value: JSONValue) -> FilterNode {
        FilterNode(key: key, value: value)
    }

    public static func == (a: FilterNode, b: FilterNode) -> Bool {
        a.op == b.op && a.children == b.children && a.key == b.key && a.value == b.value
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(op)
        hasher.combine(children)
        hasher.combine(key)
    }

    /// Reads the server's tree. A FilterCondition naming several properties
    /// means all of them, and is read as a group of all, which writes back as
    /// the same filter.
    public init(json: JSONValue) {
        let object = json.objectValue ?? [:]
        if let op = object["operator"]?.stringValue.flatMap(Operator.init(rawValue:)) {
            self.op = op
            children = (object["conditions"]?.arrayValue ?? []).map(FilterNode.init(json:))
        } else if object.count == 1, let (key, value) = object.first {
            self.key = key
            self.value = value
        } else {
            op = .all
            children = object.sorted { $0.key < $1.key }.map { .condition($0.key, $0.value) }
        }
    }

    public init(
        op: Operator? = nil, children: [FilterNode] = [], key: String = "", value: JSONValue = .null
    ) {
        self.op = op
        self.children = children
        self.key = key
        self.value = value
    }

    /// The tree the server takes.
    public var json: JSONValue {
        guard let op else { return .object([key: value]) }
        return .object([
            "operator": .string(op.rawValue), "conditions": .array(children.map(\.json)),
        ])
    }

    /// The root as stored: `{}` for an empty all-group (every message), a
    /// lone condition without a group around it, else the group.
    public var rootJSON: JSONValue {
        if op == .all, children.isEmpty { return .object([:]) }
        if op == .all, children.count == 1, !children[0].isGroup { return children[0].json }
        return json
    }

    /// Conditions in the whole tree, groups not counted.
    public var conditionCount: Int {
        isGroup ? children.reduce(0) { $0 + $1.conditionCount } : 1
    }
}

/// A filter as the editor holds it. It knows how to say itself to the
/// server and nothing about what the server will accept.
public struct FilterDraft: Hashable, Sendable {
    public var name = ""
    public var accountId: String?
    public var ofMailbox = false
    /// Always a group at the root, so the editor has one place to start.
    public var root = FilterNode.group(.all)
    public var actions: [MailRule.Action] = [MailRule.Action(type: "applyLabel")]
    public var isEnabled = true
    public var stopProcessing = false

    public init() {}

    /// A new filter for a shared mailbox's own list.
    public init(mailbox accountId: String) {
        self.accountId = accountId
        ofMailbox = true
    }

    public init(_ rule: MailRule) {
        name = rule.name
        accountId = rule.accountId
        ofMailbox = rule.ofMailbox
        actions = rule.actions
        isEnabled = rule.isEnabled
        stopProcessing = rule.stopProcessing
        let node = FilterNode(json: rule.conditions)
        root = node.isGroup ? node : .group(.all, [node])
    }

    public var conditionsJSON: JSONValue { root.rootJSON }

    /// The whole filter, for a create or an update. `ofMailbox` is the
    /// server's to keep after the create, so an update leaves it out.
    public func properties(creating: Bool) -> [String: JSONValue] {
        var properties: [String: JSONValue] = [
            "name": .string(name),
            "accountId": accountId.map(JSONValue.string) ?? .null,
            "conditions": conditionsJSON,
            "actions": .array(actions.map(\.json)),
            "isEnabled": .bool(isEnabled),
            "stopProcessing": .bool(stopProcessing),
        ]
        if creating { properties["ofMailbox"] = .bool(ofMailbox) }
        return properties
    }
}
