import Foundation

/// What the user may do in a mailbox shared with them
/// (`urn:plmail:params:jmap:shared-mailbox` in the account's capabilities,
/// pl_mail#598). The same rights the web checks; the server refuses anything
/// else with `forbidden` either way.
public struct SharedMailboxRights: Hashable, Sendable, Decodable {
    public struct Owner: Hashable, Sendable, Decodable {
        public var name: String?
        public var email: String?
    }

    public var owner: Owner?
    /// An organisation's mailbox rather than a person's.
    public var isOrganisation: Bool
    /// `read` or `organize`.
    public var mail: String
    /// `none`, `draft`, `on_behalf` or `as`.
    public var send: String
    public var manage: Bool
    public var mayFlag: Bool
    public var mayDraft: Bool
    public var maySend: Bool
    /// The mailbox's addresses the user may write from.
    public var addresses: [String]

    /// Everyone on the mailbox: the owner first, then the members.
    public var people: [Teammate]

    public var mayOrganize: Bool { manage || mail == "organize" }

    public init(
        owner: Owner? = nil, isOrganisation: Bool = false, mail: String = "read",
        send: String = "none", manage: Bool = false, mayFlag: Bool = false,
        mayDraft: Bool = false, maySend: Bool = false, addresses: [String] = [],
        people: [Teammate] = []
    ) {
        self.owner = owner
        self.isOrganisation = isOrganisation
        self.mail = mail
        self.send = send
        self.manage = manage
        self.mayFlag = mayFlag
        self.mayDraft = mayDraft
        self.maySend = maySend
        self.addresses = addresses
        self.people = people
    }

    private enum CodingKeys: String, CodingKey {
        case owner, mail, send, manage, mayFlag, mayDraft, maySend, addresses, people
        case isOrganisation = "organisation"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        owner = try? c.decodeIfPresent(Owner.self, forKey: .owner)
        isOrganisation = (try? c.decodeIfPresent(Bool.self, forKey: .isOrganisation)) ?? false
        mail = (try? c.decodeIfPresent(String.self, forKey: .mail)) ?? "read"
        send = (try? c.decodeIfPresent(String.self, forKey: .send)) ?? "none"
        manage = (try? c.decodeIfPresent(Bool.self, forKey: .manage)) ?? false
        mayFlag = (try? c.decodeIfPresent(Bool.self, forKey: .mayFlag)) ?? false
        mayDraft = (try? c.decodeIfPresent(Bool.self, forKey: .mayDraft)) ?? false
        maySend = (try? c.decodeIfPresent(Bool.self, forKey: .maySend)) ?? false
        addresses = (try? c.decodeIfPresent([String].self, forKey: .addresses)) ?? []
        people = (try? c.decodeIfPresent([Teammate].self, forKey: .people)) ?? []
    }
}

/// One person on a shared mailbox, as its conversations name them.
public struct Teammate: Hashable, Sendable, Codable, Identifiable {
    /// Their user id, which `Thread.assigneeId` and `Email.writers` use.
    public var id: String
    public var name: String
    /// Whether a conversation can be given to them: only to somebody who may
    /// answer it.
    public var mayBeAssigned: Bool

    public init(id: String, name: String, mayBeAssigned: Bool = false) {
        self.id = id
        self.name = name
        self.mayBeAssigned = mayBeAssigned
    }

    private enum CodingKeys: String, CodingKey { case id, name, mayBeAssigned }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        mayBeAssigned = (try? c.decodeIfPresent(Bool.self, forKey: .mayBeAssigned)) ?? false
    }
}

/// plMail's per-account presentation (`urn:plmail:params:jmap:account`).
public struct AccountPresentation: Hashable, Sendable, Decodable {
    /// Put away by the user: left out of everything, as the web does.
    public var hidden: Bool
    /// Managed by an administrator (shared and organisation mailboxes).
    public var managed: Bool
    /// The user's own mailbox, shared by them with somebody else: others can
    /// have its conversations open too.
    public var shared: Bool

    private enum CodingKeys: String, CodingKey { case hidden, managed, shared }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hidden = (try? c.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
        managed = (try? c.decodeIfPresent(Bool.self, forKey: .managed)) ?? false
        shared = (try? c.decodeIfPresent(Bool.self, forKey: .shared)) ?? false
    }
}

/// What an administrator allows the user (`urn:plmail:params:jmap:policies`,
/// top level of the session, pl_mail#598). Absent, or with team features off,
/// everything is allowed. The server refuses a switched-off feature's methods
/// with `forbidden` either way; this is so the app does not offer them.
public struct Policies: Hashable, Sendable, Decodable {
    /// Feature name → allowed. A name not listed is allowed.
    public var features: [String: Bool]

    public init(features: [String: Bool] = [:]) { self.features = features }

    public func allows(_ feature: String) -> Bool { features[feature] ?? true }

    /// Labels may be created.
    public var labels: Bool { allows("labels") }
    /// Calendars, contacts and tasks.
    public var groupware: Bool { allows("groupware") }
    /// False: the user's signature comes from the organisation, and
    /// `Identity/get` already returns it.
    public var ownSignature: Bool { allows("signature") }
    public var templates: Bool { allows("templates") }
    /// Filters (pl_mail#1121).
    public var rules: Bool { allows("rules") }

    private enum CodingKeys: String, CodingKey { case features }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        features = (try? c.decodeIfPresent([String: Bool].self, forKey: .features)) ?? [:]
    }
}

/// The member's own settings for one mailbox shared with them
/// (`SharedMailbox/get`, pl_mail#598). Only what the app reads.
public struct SharedMailboxSettings: Hashable, Sendable, Codable {
    /// The shared mailbox's account id.
    public var id: String
    public var nickname: String?
    public var hidden: Bool
    /// The user's unified inbox that also lists its mail, or nil.
    public var unifiedInboxID: String?

    private enum CodingKeys: String, CodingKey {
        case id, nickname, hidden
        case unifiedInboxID = "unifiedInboxId"
    }

    public init(
        id: String, nickname: String? = nil, hidden: Bool = false, unifiedInboxID: String? = nil
    ) {
        self.id = id
        self.nickname = nickname
        self.hidden = hidden
        self.unifiedInboxID = unifiedInboxID
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        nickname = try? c.decodeIfPresent(String.self, forKey: .nickname)
        hidden = (try? c.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
        unifiedInboxID = try? c.decodeIfPresent(String.self, forKey: .unifiedInboxID)
    }
}

/// `SharedMailbox/get`: no `accountId`, one object per mailbox shared with
/// the user.
public struct SharedMailboxGet: JMAPMethod {
    public static let name = "SharedMailbox/get"
    public static let capability = Capability.sharedMailbox

    public struct Arguments: Encodable, Sendable {}

    public struct Result: Decodable, Sendable {
        public var list: [SharedMailboxSettings]
    }

    public var arguments = Arguments()

    public init() {}
}
