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
        /// Older servers have no S/MIME and do not name this.
        public var smimeKey: String?
        /// Nil from a server before shared mailboxes had keys.
        public var receivingKeyToken: String?
    }

    public var kdf: KDF
    public var purposes: Purposes
    /// Whether accounts may keep decrypted mail on this server at all, and
    /// how large one message handed over may be; nil sets no bound.
    public var decryptedMailAllowed: Bool
    public var maxDecryptedMailSize: Int?

    private enum CodingKeys: String, CodingKey {
        case kdf, purposes, decryptedMailAllowed, maxDecryptedMailSize
    }

    /// Forgiving: a server that says less still yields a session, with the
    /// values every plMail server has used.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kdf = (try? c.decode(KDF.self, forKey: .kdf)) ?? KDF(wrapKeyInfo: "plmail/user-key-wrap")
        purposes =
            (try? c.decode(Purposes.self, forKey: .purposes))
            ?? Purposes(
                userKey: "plmail/user-key", addressKeyToken: "plmail/address-key-token",
                pairingTransfer: "plmail/pairing-transfer", smimeKey: "plmail/smime-key")
        decryptedMailAllowed =
            (try? c.decodeIfPresent(Bool.self, forKey: .decryptedMailAllowed)) ?? false
        maxDecryptedMailSize = try? c.decodeIfPresent(Int.self, forKey: .maxDecryptedMailSize)
    }
}

/// The same capability on one account.
public struct KeysAccountCapability: Hashable, Sendable, Decodable {
    /// The person chose to have this account's encrypted mail stored readable
    /// on the server, which needs a device with the keys to hand it over.
    public var keepsDecryptedMail: Bool?
    /// The key a shared mailbox has of its own; nil when mail to it is
    /// encrypted to its owner's.
    public var mailboxKey: MailboxKey?

    public struct MailboxKey: Hashable, Sendable, Decodable {
        public var fingerprint: String
        /// Whether this person was handed a copy yet.
        public var held: Bool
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

    /// One of the person's own S/MIME certificates, with its private key
    /// wrapped directly under the user key.
    public struct SMIMECertificate: Hashable, Sendable, Decodable {
        public var id: Int
        public var userKeyId: Int
        public var fingerprint: String
        /// PEM, like the chain.
        public var certificate: String
        public var chain: String?
        public var privateKey: String
        public var addresses: [String]
        public var subject: String?
        public var issuer: String?
        public var notBefore: String?
        public var notAfter: String?
        /// `active`, or `retired`: still opens old mail, never used for new.
        public var status: String
    }

    /// `password` or `passphrase`: which secret the keyring hangs off.
    /// The person's key that shared mailboxes' keys are handed to them under.
    public struct ReceivingKey: Hashable, Sendable, Decodable {
        public var id: Int
        public var userKeyId: Int
        public var privateKey: String
        public var token: String
    }

    /// Their copy of a shared mailbox's key: `wrapped`, opened with the
    /// receiving key, is the passphrase of `privateKey`.
    public struct MailboxKey: Hashable, Sendable, Decodable {
        public var accountId: Int
        public var fingerprint: String
        public var publicKey: String
        public var privateKey: String
        public var status: String
        public var receivingKeyId: Int
        public var wrapped: String
    }

    public var root: String
    public var rootKdf: RootKDF?
    public var userKeys: [UserKey]
    public var addressKeys: [AddressKey]
    /// Nil from a server without S/MIME.
    public var smimeCertificates: [SMIMECertificate]?
    public var receivingKeys: [ReceivingKey]?
    public var mailboxKeys: [MailboxKey]?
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
            /// Whether the person confirmed the key as the contact's. Nil from
            /// a server that does not say.
            public var pinned: Bool?
            public var origin: String?
            public var originHost: String?

            public init(
                fingerprint: String, publicKey: String, pinned: Bool? = nil,
                origin: String? = nil, originHost: String? = nil
            ) {
                self.fingerprint = fingerprint
                self.publicKey = publicKey
                self.pinned = pinned
                self.origin = origin
                self.originHost = originHost
            }
        }

        /// The current, unexpired S/MIME certificate for an address.
        public struct Certificate: Hashable, Sendable, Decodable {
            public var fingerprint: String
            /// PEM.
            public var certificate: String

            public init(fingerprint: String, certificate: String) {
                self.fingerprint = fingerprint
                self.certificate = certificate
            }
        }

        public var email: String
        public var own: Bool
        public var key: Key?
        public var smime: Certificate?
        /// `auto`, `always` or `never`: the stored default for this address.
        public var encrypt: String
        /// The same three for signing mail to this address.
        public var sign: String?

        public init(
            email: String, own: Bool = false, key: Key? = nil, smime: Certificate? = nil,
            encrypt: String = "auto", sign: String? = nil
        ) {
            self.email = email
            self.own = own
            self.key = key
            self.smime = smime
            self.encrypt = encrypt
            self.sign = sign
        }
    }

    public struct Sender: Hashable, Sendable, Decodable {
        public var email: String
        public var fingerprint: String?
        /// The fingerprint of the S/MIME certificate for the From address.
        public var smime: String?
        /// The shared mailbox whose own key `fingerprint` is.
        public var mailbox: Int?

        public init(
            email: String, fingerprint: String? = nil, smime: String? = nil, mailbox: Int? = nil
        ) {
            self.email = email
            self.fingerprint = fingerprint
            self.smime = smime
            self.mailbox = mailbox
        }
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

/// Asks what the S/MIME signature found inside an encrypted message means
/// (`ContactKey/smimeSigner`): the server has the trust store and knows the
/// sender's certificate on record, and never sees the signature itself.
public struct SMIMESignerCheck: JMAPMethod {
    public static let name = "ContactKey/smimeSigner"
    public static let capability = Capability.keys

    public struct Arguments: Encodable, Sendable {
        public var accountId: String
        public var emailId: String
        public var certificate: String
        public var chain: String
    }

    public struct Result: Decodable, Sendable {
        /// `valid`, `untrusted`, `key_changed` or `invalid`.
        public var state: String
        public var signer: String?
    }

    public var arguments: Arguments

    /// - Parameters:
    ///   - accountID: The message's account.
    ///   - emailID: The encrypted message the signature was found in.
    ///   - certificate: The signer's, as PEM.
    ///   - chain: The other certificates the signature carried, as PEM.
    public init(accountID: AccountID, emailID: EmailID, certificate: String, chain: String) {
        arguments = Arguments(
            accountId: accountID.rawValue, emailId: emailID.rawValue, certificate: certificate,
            chain: chain)
    }
}
