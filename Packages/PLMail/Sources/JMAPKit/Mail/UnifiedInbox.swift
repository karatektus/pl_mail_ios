import Foundation

/// One of the user's unified inboxes (pl_mail#265): a named list over the
/// Inbox of a set of accounts, plus the automatic **Other**, which holds the
/// accounts taken out of every other inbox. Under
/// `urn:plmail:params:jmap:unifiedinboxes`; every account answers the same
/// list. Created, named and ordered on the web only.
public struct UnifiedInbox: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    /// Nil: the app's own word — "Inbox", or "Other" for ``isOther``.
    public var name: String?
    /// A Font Awesome solid icon name, mapped to the app's own symbols.
    public var icon: String?
    public var sortOrder: Int
    public var isOther: Bool
    /// The accounts whose Inbox this lists. Several inboxes may share an
    /// account (account groups, pl_mail#783), except Other.
    public var accountIDs: [AccountID]

    public init(
        id: String, name: String? = nil, icon: String? = nil, sortOrder: Int = 0,
        isOther: Bool = false, accountIDs: [AccountID] = []
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.sortOrder = sortOrder
        self.isOther = isOther
        self.accountIDs = accountIDs
    }

    private enum CodingKeys: String, CodingKey {
        case accountIDs = "accountIds"
        case id, name, icon, sortOrder, isOther
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        icon = try container.decodeIfPresent(String.self, forKey: .icon)
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        isOther = try container.decodeIfPresent(Bool.self, forKey: .isOther) ?? false
        accountIDs = try container.decodeIfPresent([AccountID].self, forKey: .accountIDs) ?? []
    }
}

/// `UnifiedInbox/get`.
public struct UnifiedInboxGet: JMAPMethod {
    public static let name = "UnifiedInbox/get"
    public static let capability = Capability.unifiedInboxes

    public struct Arguments: Encodable, Sendable {
        public var accountID: AccountID

        private enum CodingKeys: String, CodingKey {
            case accountID = "accountId"
        }
    }

    public typealias Result = GetResult<UnifiedInbox>

    public var arguments: Arguments

    public init(accountID: AccountID) {
        arguments = Arguments(accountID: accountID)
    }
}
