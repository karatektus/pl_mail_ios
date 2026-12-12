import Foundation

/// RFC 9610 address books, in whichever account serves them (the user's
/// `local` account, a shared mailbox's account).
public struct AddressBook: Hashable, Sendable, Decodable, Identifiable {
    public struct Rights: Hashable, Sendable, Decodable {
        public var mayRead: Bool
        public var mayWrite: Bool

        private enum CodingKeys: String, CodingKey { case mayRead, mayWrite }

        public init(mayRead: Bool = true, mayWrite: Bool = false) {
            self.mayRead = mayRead
            self.mayWrite = mayWrite
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mayRead = try c.decodeIfPresent(Bool.self, forKey: .mayRead) ?? true
            mayWrite = try c.decodeIfPresent(Bool.self, forKey: .mayWrite) ?? false
        }
    }

    public var id: String
    public var name: String
    public var isDefault: Bool
    public var myRights: Rights

    private enum CodingKeys: String, CodingKey { case id, name, isDefault, myRights }

    public init(id: String, name: String, isDefault: Bool = false, myRights: Rights = Rights()) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.myRights = myRights
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        myRights = try c.decodeIfPresent(Rights.self, forKey: .myRights) ?? Rights()
    }
}

public struct AddressBookGet: JMAPMethod {
    public static let name = "AddressBook/get"
    public static let capability = Capability.ietfContacts

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var ids: [String]? = nil

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            try c.encode(accountId, forKey: .accountId)
            try c.encode(ids, forKey: .ids)
        }

        private enum Key: String, CodingKey { case accountId, ids }
    }

    public struct Result: Decodable, Sendable {
        public var state: String?
        public var list: [AddressBook]
    }

    public var arguments: Arguments

    public init(accountID: AccountID) {
        arguments = Arguments(accountId: accountID.rawValue)
    }
}

public struct ContactCardQuery: JMAPMethod {
    public static let name = "ContactCard/query"
    public static let capability = Capability.ietfContacts

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var position: Int?
        public var limit: Int?
    }

    public struct Result: Decodable, Sendable {
        public var ids: [String]
        public var total: Int?
    }

    public var arguments: Arguments

    public init(accountID: AccountID, position: Int = 0, limit: Int? = nil) {
        arguments = Arguments(
            accountId: accountID.rawValue, position: position > 0 ? position : nil, limit: limit)
    }
}

/// Cards stay raw JSON: a property the app does not edit survives a save.
public struct ContactCardGet: JMAPMethod {
    public static let name = "ContactCard/get"
    public static let capability = Capability.ietfContacts

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var ids: [String]
    }

    public struct Result: Decodable, Sendable {
        public var state: String?
        public var list: [[String: JSONValue]]
        public var notFound: [String]?
    }

    public var arguments: Arguments

    public init(accountID: AccountID, ids: [String]) {
        arguments = Arguments(accountId: accountID.rawValue, ids: ids)
    }
}

public struct ContactCardSet: JMAPMethod {
    public static let name = "ContactCard/set"
    public static let capability = Capability.ietfContacts

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var create: [String: [String: JSONValue]]?
        public var update: [String: [String: JSONValue]]?
        public var destroy: [String]?
    }

    public struct Refusal: Decodable, Sendable, Hashable {
        public var type: String
        public var description: String?
    }

    public struct Created: Decodable, Sendable { public var id: String }

    public struct Result: Decodable, Sendable {
        public var created: [String: Created]?
        public var notCreated: [String: Refusal]?
        public var notUpdated: [String: Refusal]?
        public var destroyed: [String]?
        public var notDestroyed: [String: Refusal]?

        public var refusal: Refusal? {
            notCreated?.values.first ?? notUpdated?.values.first ?? notDestroyed?.values.first
        }
    }

    public var arguments: Arguments

    public init(
        accountID: AccountID, create: [String: [String: JSONValue]]? = nil,
        update: [String: [String: JSONValue]]? = nil, destroy: [String]? = nil
    ) {
        arguments = Arguments(
            accountId: accountID.rawValue, create: create, update: update, destroy: destroy)
    }
}

/// plMail: pairs of the user's own contacts that look like one person.
public struct ContactDuplicates: JMAPMethod {
    public static let name = "Contact/duplicates"
    public static let capability = Capability.contacts

    public struct Arguments: Encodable, Sendable { public var accountId: String }

    public struct Pair: Decodable, Sendable, Hashable {
        public var ids: [String]
        public var confidence: Int
        public var reasons: [String]

        private enum CodingKeys: String, CodingKey { case ids, confidence, reasons }

        public init(ids: [String], confidence: Int = 0, reasons: [String] = []) {
            self.ids = ids
            self.confidence = confidence
            self.reasons = reasons
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ids = try c.decodeIfPresent([String].self, forKey: .ids) ?? []
            confidence = try c.decodeIfPresent(Int.self, forKey: .confidence) ?? 0
            reasons = try c.decodeIfPresent([String].self, forKey: .reasons) ?? []
        }
    }

    public struct Result: Decodable, Sendable { public var pairs: [Pair] }

    public var arguments: Arguments

    public init(accountID: AccountID) { arguments = Arguments(accountId: accountID.rawValue) }
}

/// plMail: folds contacts into one; undone with ``ContactMergeUndo``.
public struct ContactMerge: JMAPMethod {
    public static let name = "Contact/merge"
    public static let capability = Capability.contacts

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var keepId: String
        public var mergeIds: [String]
    }

    public struct Result: Decodable, Sendable { public var mergeRecordId: String }

    public var arguments: Arguments

    public init(accountID: AccountID, keep: String, merge: [String]) {
        arguments = Arguments(accountId: accountID.rawValue, keepId: keep, mergeIds: merge)
    }
}

public struct ContactMergeUndo: JMAPMethod {
    public static let name = "Contact/mergeUndo"
    public static let capability = Capability.contacts

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var mergeRecordId: String
    }

    public struct Result: Decodable, Sendable {}

    public var arguments: Arguments

    public init(accountID: AccountID, mergeRecordID: String) {
        arguments = Arguments(accountId: accountID.rawValue, mergeRecordId: mergeRecordID)
    }
}
