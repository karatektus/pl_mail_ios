import Foundation

/// A reusable message the user (or their organisation) wrote
/// (`urn:plmail:params:jmap:templates`). Per user: no `accountId` argument;
/// `accountId` here is the mail account it is filed under.
public struct MailTemplate: Hashable, Sendable, Decodable, Identifiable {
    public struct Organisation: Hashable, Sendable, Decodable {
        public var everyone: Bool
        public var group: String?
    }

    public var id: String
    public var name: String
    public var subject: String?
    /// Stored form, `{{tokens}}` and all: never inserted, only edited.
    public var htmlBody: String
    public var accountId: String?
    public var folderId: String?
    /// Set for a template an administrator wrote: read-only.
    public var organisation: Organisation?

    public init(
        id: String, name: String, subject: String? = nil, htmlBody: String = "",
        accountId: String? = nil,
        folderId: String? = nil, organisation: Organisation? = nil
    ) {
        self.id = id
        self.name = name
        self.subject = subject
        self.htmlBody = htmlBody
        self.accountId = accountId
        self.folderId = folderId
        self.organisation = organisation
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, subject, htmlBody, accountId, folderId, organisation
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        subject = try c.decodeIfPresent(String.self, forKey: .subject)
        htmlBody = try c.decodeIfPresent(String.self, forKey: .htmlBody) ?? ""
        accountId = try c.decodeIfPresent(String.self, forKey: .accountId)
        folderId = try c.decodeIfPresent(String.self, forKey: .folderId)
        organisation = try c.decodeIfPresent(Organisation.self, forKey: .organisation)
    }
}

public struct TemplateFolder: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var name: String
    public var accountId: String?
    public var parentId: String?
}

public struct TemplateGet: JMAPMethod {
    public static let name = "Template/get"
    public static let capability = Capability.templates

    public struct Arguments: Encodable, Sendable {
        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            try c.encodeNil(forKey: .ids)
        }

        private enum Key: String, CodingKey { case ids }
    }

    public struct Result: Decodable, Sendable {
        public var state: String?
        public var list: [MailTemplate]
    }

    public var arguments = Arguments()

    public init() {}
}

public struct TemplateFolderGet: JMAPMethod {
    public static let name = "TemplateFolder/get"
    public static let capability = Capability.templates

    public struct Result: Decodable, Sendable {
        public var list: [TemplateFolder]
    }

    public var arguments = TemplateGet.Arguments()

    public init() {}
}

/// What a create or an update writes. Nil fields are left as they are.
public struct TemplateFields: Encodable, Sendable {
    public var name: String?
    public var subject: String??
    public var htmlBody: String?
    /// Moves it to this account's top level (`.some(nil)`: the top level).
    public var accountId: String??

    public init(
        name: String? = nil, subject: String?? = nil, htmlBody: String? = nil,
        accountId: String?? = nil
    ) {
        self.name = name
        self.subject = subject
        self.htmlBody = htmlBody
        self.accountId = accountId
    }

    private enum CodingKeys: String, CodingKey { case name, subject, htmlBody, accountId, folderId }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        if let subject {
            if let subject, subject.isEmpty == false {
                try c.encode(subject, forKey: .subject)
            } else {
                try c.encodeNil(forKey: .subject)
            }
        }
        try c.encodeIfPresent(htmlBody, forKey: .htmlBody)
        if let accountId {
            try c.encodeNil(forKey: .folderId)
            if let accountId {
                try c.encode(accountId, forKey: .accountId)
            } else {
                try c.encodeNil(forKey: .accountId)
            }
        }
    }
}

public struct TemplateSet: JMAPMethod {
    public static let name = "Template/set"
    public static let capability = Capability.templates

    public struct Arguments: Encodable, Sendable {
        public var create: [String: TemplateFields]?
        public var update: [String: TemplateFields]?
        public var destroy: [String]?
    }

    public struct Refusal: Decodable, Sendable, Hashable {
        public var type: String
        public var description: String?
    }

    public struct Result: Decodable, Sendable {
        public var created: [String: MailTemplate.Created]?
        public var notCreated: [String: Refusal]?
        public var notUpdated: [String: Refusal]?
        public var notDestroyed: [String: Refusal]?

        public var refusal: Refusal? {
            notCreated?.values.first ?? notUpdated?.values.first ?? notDestroyed?.values.first
        }
    }

    public var arguments: Arguments

    public init(
        create: [String: TemplateFields]? = nil, update: [String: TemplateFields]? = nil,
        destroy: [String]? = nil
    ) {
        arguments = Arguments(create: create, update: update, destroy: destroy)
    }
}

extension MailTemplate {
    public struct Created: Decodable, Sendable, Hashable {
        public var id: String
    }
}

/// Renders a template for insertion: variables filled from From, the
/// recipient and the date, in the user's language and zone.
public struct TemplateRender: JMAPMethod {
    public static let name = "Template/render"
    public static let capability = Capability.templates

    public struct Recipient: Encodable, Sendable {
        public var name: String?
        public var email: String
    }

    public struct Arguments: Encodable, Sendable {
        public var id: String
        public var accountId: String
        public var identityId: String?
        public var recipient: Recipient?
    }

    public struct Result: Decodable, Sendable {
        public var subject: String?
        public var htmlBody: String
        public var textBody: String?
        /// Recipient variables that could not be answered yet.
        public var openVariables: [String]?
    }

    public var arguments: Arguments

    public init(id: String, accountID: AccountID, identityID: IdentityID?, recipient: EmailAddress?)
    {
        arguments = Arguments(
            id: id, accountId: accountID.rawValue, identityId: identityID?.rawValue,
            recipient: recipient.map { Recipient(name: $0.name, email: $0.email) })
    }
}

/// `urn:plmail:params:jmap:templates` in the Session: the vocabulary of
/// variables to offer, exactly these.
public struct TemplatesCapability: Hashable, Sendable, Decodable {
    public struct Variable: Hashable, Sendable, Decodable {
        public var name: String
        public var group: String?
        public var filledBy: String?
    }

    public var variables: [Variable]
    public var dateFormats: [String]

    private enum CodingKeys: String, CodingKey { case variables, dateFormats }

    public init(variables: [Variable] = [], dateFormats: [String] = []) {
        self.variables = variables
        self.dateFormats = dateFormats
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        variables = (try? c.decodeIfPresent([Variable].self, forKey: .variables)) ?? []
        dateFormats = (try? c.decodeIfPresent([String].self, forKey: .dateFormats)) ?? []
    }
}
