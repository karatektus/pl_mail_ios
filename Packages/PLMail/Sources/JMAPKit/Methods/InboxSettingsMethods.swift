import Foundation

/// The answer to an InboxTab/set or UnifiedInbox/set (pl_mail#1124). A
/// refusal's `description` is the web's own sentence in the user's
/// language, so it is shown as it is.
public struct ObjectSetResult: Decodable, Sendable {
    public struct Created: Decodable, Sendable {
        public var id: String
    }

    public var created: [String: Created]?
    public var notCreated: [String: MailRuleSet.Refusal]?
    public var notUpdated: [String: MailRuleSet.Refusal]?
    public var notDestroyed: [String: MailRuleSet.Refusal]?

    /// The first refusal's words, if anything was refused.
    public var refusal: String? {
        let all = [notCreated, notUpdated, notDestroyed].compactMap { $0 }.flatMap(\.values)
        guard let first = all.first else { return nil }
        return first.description ?? first.type
    }
}

/// The arguments every per-account /set here takes.
public struct AccountSetArguments: Encodable, Sendable {
    public var accountId: String
    public var create: [String: [String: JSONValue]]?
    public var update: [String: [String: JSONValue]]?
    public var destroy: [String]?
}

/// `InboxTab/set`: Settings → Categories. Built-ins are switched with
/// `isEnabled`, the user's own are made, renamed and destroyed, and any but
/// Primary is moved with `sortOrder`.
public struct InboxTabSet: JMAPMethod {
    public static let name = "InboxTab/set"
    public static let capability = Capability.inboxTabs
    public typealias Result = ObjectSetResult

    public var arguments: AccountSetArguments

    public init(
        accountId: String, create: [String: [String: JSONValue]]? = nil,
        update: [String: [String: JSONValue]]? = nil, destroy: [String]? = nil
    ) {
        arguments = AccountSetArguments(
            accountId: accountId, create: create, update: update, destroy: destroy)
    }
}

/// `UnifiedInbox/set`: Settings → Inboxes.
public struct UnifiedInboxSet: JMAPMethod {
    public static let name = "UnifiedInbox/set"
    public static let capability = Capability.unifiedInboxes
    public typealias Result = ObjectSetResult

    public var arguments: AccountSetArguments

    public init(
        accountId: String, create: [String: [String: JSONValue]]? = nil,
        update: [String: [String: JSONValue]]? = nil, destroy: [String]? = nil
    ) {
        arguments = AccountSetArguments(
            accountId: accountId, create: create, update: update, destroy: destroy)
    }
}
