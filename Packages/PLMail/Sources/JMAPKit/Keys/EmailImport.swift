import Foundation

/// `Email/import` (RFC 8621 §4.8) of a message built on the device: for
/// end-to-end encrypted mail, whose body the server cannot write.
///
/// plMail's extension: `fingerprints` names every key the message is
/// encrypted to and `signer` the key that signed it. The server refuses the
/// import (`forbidden`) unless those are each recipient's current key, so
/// nothing is sent that a recipient cannot open.
public struct EmailImport: JMAPMethod {
    public static let name = "Email/import"
    public static let capability = Capability.mail
    public static let creationID = "sealed"

    public struct Imported: Encodable, Sendable {
        public var blobId: String
        public var mailboxIds: [String: Bool]
        public var keywords: [String: Bool]
        public var fingerprints: [String]?
        public var signer: String?
    }

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var emails: [String: Imported]
    }

    public struct Created: Decodable, Sendable {
        public var id: EmailID
    }

    public struct Refusal: Decodable, Sendable {
        public var type: String
        public var description: String?
    }

    public struct Result: Decodable, Sendable {
        public var created: [String: Created]?
        public var notCreated: [String: Refusal]?
    }

    /// With `fingerprints`, the request must also `declare(.keys)`.
    public var arguments: Arguments

    public init(
        accountID: AccountID, blobID: BlobID, mailboxID: MailboxID, keywords: [String],
        fingerprints: [String]? = nil, signer: String? = nil
    ) {
        arguments = Arguments(
            accountId: accountID.rawValue,
            emails: [
                Self.creationID: Imported(
                    blobId: blobID.rawValue, mailboxIds: [mailboxID.rawValue: true],
                    keywords: Dictionary(uniqueKeysWithValues: keywords.map { ($0, true) }),
                    fingerprints: fingerprints, signer: signer)
            ])
    }
}
