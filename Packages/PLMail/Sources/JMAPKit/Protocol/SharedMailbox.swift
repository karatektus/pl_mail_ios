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

    public var mayOrganize: Bool { manage || mail == "organize" }

    public init(
        owner: Owner? = nil, isOrganisation: Bool = false, mail: String = "read",
        send: String = "none", manage: Bool = false, mayFlag: Bool = false,
        mayDraft: Bool = false, maySend: Bool = false, addresses: [String] = []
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
    }

    private enum CodingKeys: String, CodingKey {
        case owner, mail, send, manage, mayFlag, mayDraft, maySend, addresses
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
    }
}

/// plMail's per-account presentation (`urn:plmail:params:jmap:account`).
public struct AccountPresentation: Hashable, Sendable, Decodable {
    /// Put away by the user: left out of everything, as the web does.
    public var hidden: Bool
    /// Managed by an administrator (shared and organisation mailboxes).
    public var managed: Bool

    private enum CodingKeys: String, CodingKey { case hidden, managed }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hidden = (try? c.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
        managed = (try? c.decodeIfPresent(Bool.self, forKey: .managed)) ?? false
    }
}
