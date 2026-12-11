import Foundation

/// `urn:plmail:params:jmap:keys` at the top of the session: the constants
/// end-to-end encryption needs (pl_mail#28).
public struct KeysCapability: Hashable, Sendable, Decodable {
    public struct KDF: Hashable, Sendable, Decodable {
        public var wrapKeyInfo: String
    }

    public struct Purposes: Hashable, Sendable, Decodable {
        public var userKey: String
        public var addressKeyToken: String
        public var pairingTransfer: String
    }

    public var kdf: KDF
    public var purposes: Purposes

    private enum CodingKeys: String, CodingKey { case kdf, purposes }

    /// Forgiving: a server that says less still yields a session, with the
    /// values every plMail server has used.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kdf = (try? c.decode(KDF.self, forKey: .kdf)) ?? KDF(wrapKeyInfo: "plmail/user-key-wrap")
        purposes =
            (try? c.decode(Purposes.self, forKey: .purposes))
            ?? Purposes(
                userKey: "plmail/user-key", addressKeyToken: "plmail/address-key-token",
                pairingTransfer: "plmail/pairing-transfer")
    }
}

/// The user's keyring (`Keyring/get`, one object, id `singleton`). The
/// server holds nothing readable: every key is wrapped.
public struct Keyring: Hashable, Sendable, Decodable {
    public struct RootKDF: Hashable, Sendable, Decodable {
        /// Base64; nil when encryption is not set up yet.
        public var salt: String?
        public var iterations: Int
    }

    public struct UserKey: Hashable, Sendable, Decodable {
        public var id: Int
        public var wrapped: String
        public var status: String
    }

    public struct AddressKey: Hashable, Sendable, Decodable {
        public struct Address: Hashable, Sendable, Decodable {
            public var email: String
            public var primary: Bool
        }

        public var id: Int
        public var userKeyId: Int
        public var fingerprint: String
        public var publicKey: String
        public var privateKey: String
        public var token: String
        public var status: String
        public var addresses: [Address]
    }

    /// `password` or `passphrase`: which secret the keyring hangs off.
    public var root: String
    public var rootKdf: RootKDF?
    public var userKeys: [UserKey]
    public var addressKeys: [AddressKey]
}

public struct KeyringGet: JMAPMethod {
    public static let name = "Keyring/get"
    public static let capability = Capability.keys

    public struct Arguments: Encodable, Sendable {}

    public struct Result: Decodable, Sendable {
        public var list: [Keyring]
    }

    public var arguments = Arguments()

    public init() {}
}

/// What plMail knows about each recipient's key, and the sender's
/// (`ContactKey/lookup`).
public struct ContactKeyLookup: JMAPMethod {
    public static let name = "ContactKey/lookup"
    public static let capability = Capability.keys

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var emails: [String]
        public var lookup: Bool
        public var from: String
    }

    public struct Recipient: Hashable, Sendable, Decodable {
        public struct Key: Hashable, Sendable, Decodable {
            public var fingerprint: String
            public var publicKey: String
            public var origin: String?
            public var originHost: String?

            public init(
                fingerprint: String, publicKey: String, origin: String? = nil,
                originHost: String? = nil
            ) {
                self.fingerprint = fingerprint
                self.publicKey = publicKey
                self.origin = origin
                self.originHost = originHost
            }
        }

        public var email: String
        public var own: Bool
        public var key: Key?
        /// `auto`, `always` or `never`: the stored default for this address.
        public var encrypt: String

        public init(email: String, own: Bool = false, key: Key? = nil, encrypt: String = "auto") {
            self.email = email
            self.own = own
            self.key = key
            self.encrypt = encrypt
        }
    }

    public struct Sender: Hashable, Sendable, Decodable {
        public var email: String
        public var fingerprint: String?
    }

    public struct Result: Decodable, Sendable {
        public var recipients: [Recipient]
        public var sender: Sender?
    }

    public var arguments: Arguments

    public init(accountID: AccountID, emails: [String], from: String, lookup: Bool = true) {
        arguments = Arguments(
            accountId: accountID.rawValue, emails: emails, lookup: lookup, from: from)
    }
}

/// Remembers encryption on, off or automatic for one address
/// (`RecipientPolicy/set`, pl_mail#703).
public struct RecipientPolicySet: JMAPMethod {
    public static let name = "RecipientPolicy/set"
    public static let capability = Capability.keys

    public struct Arguments: Encodable, Sendable {
        public var email: String
        public var encrypt: String
    }

    public struct Result: Decodable, Sendable {
        public var email: String
        public var encrypt: String
    }

    public var arguments: Arguments

    public init(email: String, encrypt: String) {
        arguments = Arguments(email: email, encrypt: encrypt)
    }
}
