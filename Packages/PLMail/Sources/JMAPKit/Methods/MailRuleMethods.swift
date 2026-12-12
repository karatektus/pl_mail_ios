import Foundation

/// A filter the person edits (pl_mail#1121), as Settings → Filters on the web
/// keeps it: their own, or a shared mailbox's own (`ofMailbox`). Conditions
/// are the server's tree; labels in it and in the actions are label ids, as
/// `Mailbox.labelId` gives them. What a filter may say is the server's to
/// decide: see ``MailRulePreview``.
public struct MailRule: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var name: String
    /// nil: every account. A mailbox's own filter names the mailbox.
    public var accountId: String?
    /// A shared mailbox's own filter, run on its mail (pl_mail#1016).
    public var ofMailbox: Bool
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
        public var labelId: String?
        public var inboxTabId: String?
        public var integrationId: String?
        public var folder: String?

        public init(
            type: String, labelId: String? = nil, inboxTabId: String? = nil,
            integrationId: String? = nil, folder: String? = nil
        ) {
            self.type = type
            self.labelId = labelId
            self.inboxTabId = inboxTabId
            self.integrationId = integrationId
            self.folder = folder
        }

        /// The action as the server takes it: only the keys its type uses.
        public var json: JSONValue {
            var object: [String: JSONValue] = ["type": .string(type)]
            if let labelId { object["labelId"] = .string(labelId) }
            if let inboxTabId { object["inboxTabId"] = .string(inboxTabId) }
            if let integrationId { object["integrationId"] = .string(integrationId) }
            if let folder { object["folder"] = .string(folder) }
            return .object(object)
        }
    }

    public init(
        id: String, name: String, accountId: String? = nil, ofMailbox: Bool = false,
        conditions: JSONValue = .object([:]),
        actions: [Action], isEnabled: Bool = true, stopProcessing: Bool = false,
        sortOrder: Int = 0, runState: String = "idle", runProcessed: Int = 0
    ) {
        self.id = id
        self.name = name
        self.accountId = accountId
        self.ofMailbox = ofMailbox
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
        /// The shared mailboxes whose own filters the person edits.
        public var mailboxes: [String]?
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

/// What the web shows under its editor: whether the conditions are valid,
/// and how many messages they would catch. The server's validator and SQL,
/// so the app checks nothing itself.
public struct MailRulePreview: JMAPMethod {
    public static let name = "MailRule/preview"
    public static let capability = Capability.rules

    public struct Arguments: Encodable, Sendable {
        public var conditions: JSONValue
        public var ruleAccountId: String?
        public var ofMailbox: Bool
    }

    public struct Result: Decodable, Sendable, Hashable {
        public var valid: Bool
        public var count: Int?
        public var capped: Bool?
        public var error: String?
    }

    public var arguments: Arguments

    public init(conditions: JSONValue, accountId: String?, ofMailbox: Bool) {
        arguments = Arguments(
            conditions: conditions, ruleAccountId: accountId, ofMailbox: ofMailbox)
    }
}

/// The filter vocabulary, from the session: which condition says what kind
/// of value, and which actions exist. The editor is built from it.
public struct RulesCapability: Hashable, Sendable, Decodable {
    /// Kind → condition names: text, sender, pattern, header, integer,
    /// label, date, boolean, keyword.
    public var conditions: [String: [String]]
    public var keywords: [String]
    public var operators: [String]
    public var actions: [String]
    public var maxConditions: Int
    public var maxDepth: Int

    public init(
        conditions: [String: [String]] = [:], keywords: [String] = [],
        operators: [String] = ["AND", "OR", "NOT"], actions: [String] = [],
        maxConditions: Int = 100, maxDepth: Int = 10
    ) {
        self.conditions = conditions
        self.keywords = keywords
        self.operators = operators
        self.actions = actions
        self.maxConditions = maxConditions
        self.maxDepth = maxDepth
    }

    /// The kind of value a condition takes, or nil for one this server does
    /// not list.
    public func kind(of condition: String) -> String? {
        conditions.first { $0.value.contains(condition) }?.key
    }
}

/// Inbox tabs (`InboxTab/get`): the built-ins and the person's own.
public struct InboxTabInfo: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var name: String?
    public var builtIn: String?
    public var isEnabled: Bool
    public var sortOrder: Int
}

public struct InboxTabGet: JMAPMethod {
    public static let name = "InboxTab/get"
    public static let capability = Capability.inboxTabs

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            try c.encode(accountId, forKey: .accountId)
            try c.encodeNil(forKey: .ids)
        }
        private enum Key: String, CodingKey { case accountId, ids }
    }

    public struct Result: Decodable, Sendable {
        public var list: [InboxTabInfo]
    }

    public var arguments: Arguments

    public init(accountId: String) {
        arguments = Arguments(accountId: accountId)
    }
}

/// A connected service (`Integration/get`), as far as filters need it.
public struct IntegrationInfo: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var name: String
    public var providerName: String?
    public var canUpload: Bool
}

public struct IntegrationGet: JMAPMethod {
    public static let name = "Integration/get"
    public static let capability = Capability.integrations

    public struct Result: Decodable, Sendable {
        public var list: [IntegrationInfo]
    }

    public var arguments = TemplateGet.Arguments()

    public init() {}
}
