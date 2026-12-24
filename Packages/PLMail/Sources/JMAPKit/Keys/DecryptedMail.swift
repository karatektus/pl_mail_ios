/// Encrypted messages of an account that keeps decrypted mail which nobody has
/// handed over yet (`DecryptedMail/pending`).
public struct DecryptedMailPending: JMAPMethod {
    public static let name = "DecryptedMail/pending"
    public static let capability = Capability.keys

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var limit: Int
    }

    public struct Result: Decodable, Sendable {
        public var ids: [EmailID]
    }

    public var arguments: Arguments

    public init(accountID: AccountID, limit: Int) {
        arguments = Arguments(accountId: accountID.rawValue, limit: limit)
    }
}

/// Hands decrypted messages over (`DecryptedMail/store`): each an uploaded
/// blob holding the whole inner MIME message, which the server parses itself.
public struct DecryptedMailStore: JMAPMethod {
    public static let name = "DecryptedMail/store"
    public static let capability = Capability.keys

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var emails: [String: String]
    }

    public struct Result: Decodable, Sendable {
        public var stored: [EmailID]
    }

    public var arguments: Arguments

    public init(accountID: AccountID, emails: [EmailID: BlobID]) {
        arguments = Arguments(
            accountId: accountID.rawValue,
            emails: Dictionary(
                uniqueKeysWithValues: emails.map { ($0.key.rawValue, $0.value.rawValue) }))
    }
}
