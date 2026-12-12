import Foundation

/// One of the person's own filters (pl_mail#1121), as Settings → Filters on
/// the web keeps it. Conditions stay the server's tree; labels in it and in
/// the actions are Mailbox ids.
public struct MailRule: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var name: String
    /// nil: every account.
    public var accountId: String?
    /// The FilterOperator/FilterCondition tree, `{}` for every message.
    public var conditions: JSONValue
    public var actions: [Action]
    public var isEnabled: Bool
    public var stopProcessing: Bool
    public var sortOrder: Int
    /// idle, queued, running, completed or failed.
    public var runState: String
    public var runProcessed: Int

    public struct Action: Hashable, Sendable, Codable {
        public var type: String
        public var mailboxId: String?
        public var inboxTabId: String?
        public var integrationId: String?
        public var folder: String?

        public init(
            type: String, mailboxId: String? = nil, inboxTabId: String? = nil,
            integrationId: String? = nil, folder: String? = nil
        ) {
            self.type = type
            self.mailboxId = mailboxId
            self.inboxTabId = inboxTabId
            self.integrationId = integrationId
            self.folder = folder
        }

        /// The action as the server takes it: only the keys its type uses.
        public var json: JSONValue {
            var object: [String: JSONValue] = ["type": .string(type)]
            if let mailboxId { object["mailboxId"] = .string(mailboxId) }
            if let inboxTabId { object["inboxTabId"] = .string(inboxTabId) }
            if let integrationId { object["integrationId"] = .string(integrationId) }
            if let folder { object["folder"] = .string(folder) }
            return .object(object)
        }
    }

    public init(
        id: String, name: String, accountId: String? = nil, conditions: JSONValue = .object([:]),
        actions: [Action], isEnabled: Bool = true, stopProcessing: Bool = false,
        sortOrder: Int = 0, runState: String = "idle", runProcessed: Int = 0
    ) {
        self.id = id
        self.name = name
        self.accountId = accountId
        self.conditions = conditions
        self.actions = actions
        self.isEnabled = isEnabled
        self.stopProcessing = stopProcessing
        self.sortOrder = sortOrder
        self.runState = runState
        self.runProcessed = runProcessed
    }

    /// True while "apply to existing mail" has not finished.
    public var isRunning: Bool { runState == "queued" || runState == "running" }
}

public struct MailRuleGet: JMAPMethod {
    public static let name = "MailRule/get"
    public static let capability = Capability.rules

    public struct Result: Decodable, Sendable {
        public var state: String
        public var list: [MailRule]
    }

    public var arguments = TemplateGet.Arguments()

    public init() {}
}

public struct MailRuleSet: JMAPMethod {
    public static let name = "MailRule/set"
    public static let capability = Capability.rules

    public struct Arguments: Encodable, Sendable {
        public var create: [String: [String: JSONValue]]?
        public var update: [String: [String: JSONValue]]?
        public var destroy: [String]?
    }

    public struct Refusal: Decodable, Sendable, Hashable {
        public var type: String
        public var description: String?
    }

    public struct Created: Decodable, Sendable {
        public var id: String
    }

    public struct Result: Decodable, Sendable {
        public var created: [String: Created]?
        public var notCreated: [String: Refusal]?
        public var notUpdated: [String: Refusal]?
        public var notDestroyed: [String: Refusal]?
    }

    public var arguments: Arguments

    public init(
        create: [String: [String: JSONValue]]? = nil,
        update: [String: [String: JSONValue]]? = nil, destroy: [String]? = nil
    ) {
        arguments = Arguments(create: create, update: update, destroy: destroy)
    }
}

public struct MailRuleRun: JMAPMethod {
    public static let name = "MailRule/run"
    public static let capability = Capability.rules

    public struct Arguments: Encodable, Sendable {
        public var ids: [String]
    }

    public struct Result: Decodable, Sendable {
        public var queued: [String]
        public var notQueued: [String: MailRuleSet.Refusal]?
    }

    public var arguments: Arguments

    public init(ids: [String]) {
        arguments = Arguments(ids: ids)
    }
}
