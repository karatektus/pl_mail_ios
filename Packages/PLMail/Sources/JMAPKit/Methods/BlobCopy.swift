import Foundation

/// RFC 8620 §6.3: copies blobs from one of the user's accounts to another,
/// each an upload of the target account (pl_mail#940).
public struct BlobCopy: JMAPMethod {
    public static let name = "Blob/copy"
    public static let capability = Capability.core

    public struct Arguments: Encodable, Sendable {
        public var fromAccountId: String
        public var accountId: String
        public var blobIds: [String]
    }

    public struct Refusal: Decodable, Sendable {
        public var type: String
        public var description: String?
    }

    public struct Result: Decodable, Sendable {
        /// Old blob id → its copy in the target account.
        public var copied: [String: String]?
        public var notCopied: [String: Refusal]?
    }

    public var arguments: Arguments

    public init(from source: AccountID, to target: AccountID, blobIDs: [BlobID]) {
        arguments = Arguments(
            fromAccountId: source.rawValue, accountId: target.rawValue,
            blobIds: blobIDs.map(\.rawValue))
    }
}
