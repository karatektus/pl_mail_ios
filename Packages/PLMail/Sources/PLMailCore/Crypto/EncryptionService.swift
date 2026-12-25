import Foundation
import JMAPKit
import Observation
import PGPKit
import SMIMEKit
import os

/// End-to-end encryption on this device (pl_mail#28): the keyring from the
/// server, the user keys from the Keychain, the address keys they open.
///
/// The server never holds anything readable. The user keys are opened once,
/// with the plMail password (or the encryption passphrase on a single
/// sign-on account), and kept in the Keychain; the address keys hang off
/// them, so new addresses and renewed keys need nothing more.
@MainActor
@Observable
public final class EncryptionService {
    public enum State: Equatable, Sendable {
        case unknown
        /// The server has no end-to-end encryption.
        case unavailable
        /// The user has no keys yet; they are made in the web app.
        case notSetUp
        /// Keys exist; this device has not been given them. `root` says what
        /// to ask for: `password` or `passphrase`.
        case locked(root: String)
        case unlocked
    }

    /// An address key, opened.
    public struct AddressKey: Sendable {
        public var fingerprint: String
        public var addresses: [Keyring.AddressKey.Address]
        public var isActive: Bool
        public var key: SecretKey
        /// Armored, as the server keeps it.
        public var publicKey: String
    }

    /// This person's copy of a shared mailbox's own key, opened. A replaced
    /// one still opens old mail and signs nothing.
    public struct MailboxKey: Sendable {
        public var accountID: AccountID
        public var fingerprint: String
        public var isActive: Bool
        public var key: SecretKey
        public var publicKey: String
    }

    /// One of the person's S/MIME certificates, with its key opened.
    public struct OwnCertificate: Sendable {
        public var fingerprint: String
        public var addresses: [String]
        public var issuer: String?
        public var notBefore: Date?
        public var notAfter: Date?
        public var isActive: Bool
        var identity: SMIMEIdentity

        public func isExpired(at date: Date = .now) -> Bool {
            notAfter.map { $0 <= date } ?? false
        }

        /// Whether it may sign mail from `address`: every certificate opens
        /// old mail, only a current one is used for new.
        func serves(_ address: String, at date: Date = .now) -> Bool {
            isActive && isExpired(at: date) == false && (notBefore.map { $0 <= date } ?? true)
                && addresses.contains { $0.caseInsensitiveCompare(address) == .orderedSame }
        }
    }

    /// What the user keys open.
    private struct Opened: Sendable {
        var addressKeys: [AddressKey]
        var certificates: [OwnCertificate]
        var mailboxKeys: [MailboxKey]
        var isEmpty: Bool { addressKeys.isEmpty && certificates.isEmpty }
    }

    public private(set) var state: State = .unknown
    public private(set) var addressKeys: [AddressKey] = []
    public private(set) var certificates: [OwnCertificate] = []
    public private(set) var mailboxKeys: [MailboxKey] = []
    /// The accounts that are shared mailboxes with a key of their own, held
    /// or not.
    private var keyedMailboxes: Set<AccountID> = []

    private let client: JMAPClient
    private let server: String
    private let vault: KeyVault
    private var keyring: Keyring?
    private var capability: KeysCapability?
    private let logger = Logger(subsystem: "de.plmail", category: "encryption")

    public init(client: JMAPClient, server: String, vault: KeyVault = KeychainVault()) {
        self.client = client
        self.server = server
        self.vault = vault
    }

    /// Every opened key for an account's mail, retired ones too: old mail was
    /// encrypted to them. A shared mailbox's mail opens with its own keys and
    /// nothing else, since the person's were never what it was sent to.
    public func decryptionKeys(for account: AccountID) -> [SecretKey] {
        guard hasOwnKey(account) else { return addressKeys.map(\.key) }
        return mailboxKeys.filter { $0.accountID == account }.map(\.key)
    }

    private func hasOwnKey(_ account: AccountID) -> Bool {
        keyedMailboxes.contains(account) || mailboxKeys.contains { $0.accountID == account }
    }

    /// Whether the account is a shared mailbox whose key this person was not
    /// handed yet.
    func isWaitingForKey(_ account: AccountID) -> Bool {
        state == .unlocked && hasOwnKey(account)
            && mailboxKeys.contains { $0.accountID == account } == false
    }

    /// The public halves of every key of this person's, their mailboxes' too:
    /// what a colleague signed as the mailbox is the mailbox's own.
    private var ownKeys: [(fingerprint: String, key: PublicKey)] {
        addressKeys.map { ($0.fingerprint, $0.key.publicKey) }
            + mailboxKeys.map { ($0.fingerprint, $0.key.publicKey) }
    }

    /// The active key whose primary address is `address`, else any active
    /// key naming it.
    public func signingKey(for address: String) -> AddressKey? {
        let wanted = address.lowercased()
        let active = addressKeys.filter(\.isActive)
        return active.first {
            $0.addresses.contains { $0.email.lowercased() == wanted && $0.primary }
        }
            ?? active.first { $0.addresses.contains { $0.email.lowercased() == wanted } }
    }

    /// Reads the keyring and opens what the Keychain's user keys open.
    public func refresh() async {
        do {
            let session = try await client.session()
            guard let capability = session.capabilities.keys else {
                state = .unavailable
                return
            }
            self.capability = capability
            var builder = RequestBuilder(session: session)
            let call = builder.add(KeyringGet())
            guard let keyring = try await client.send(builder).result(of: call).list.first else {
                state = .notSetUp
                return
            }
            self.keyring = keyring
            keyedMailboxes = Set(
                session.accounts.filter { $0.value.accountCapabilities.keys?.mailboxKey != nil }
                    .keys)
            guard keyring.rootKdf?.salt != nil, keyring.userKeys.isEmpty == false else {
                state = .notSetUp
                return
            }
            take(
                await Self.open(
                    keyring, userKeys: vault.userKeys(server: server), capability: capability),
                root: keyring.root)
        } catch {
            logger.error("Keyring/get failed: \(error, privacy: .public)")
        }
    }

    /// Opens the user keys with the account's secret and keeps them.
    /// - Returns: False when the secret opens none of them.
    public func unlock(secret: String) async -> Bool {
        guard let keyring, let capability, let kdf = keyring.rootKdf, let salt = kdf.salt else {
            return false
        }
        let info = capability.kdf.wrapKeyInfo
        let purpose = capability.purposes.userKey
        let opened: [Int: [UInt8]] = await Task.detached(priority: .userInitiated) {
            guard
                let wrapKey = KeyWrapping.wrapKey(
                    secret: secret, salt: salt, iterations: kdf.iterations, info: info)
            else { return [:] }
            var keys: [Int: [UInt8]] = [:]
            for userKey in keyring.userKeys {
                if let key = try? KeyWrapping.open(userKey.wrapped, with: wrapKey, purpose: purpose)
                {
                    keys[userKey.id] = key
                }
            }
            return keys
        }.value
        guard opened.isEmpty == false else { return false }
        vault.store(opened, server: server)
        failures = [:]
        take(
            await Self.open(keyring, userKeys: opened, capability: capability), root: keyring.root)
        return true
    }

    private func take(_ opened: Opened, root: String) {
        if certificates.map(\.fingerprint) != opened.certificates.map(\.fingerprint)
            || mailboxKeys.map(\.fingerprint) != opened.mailboxKeys.map(\.fingerprint)
        {
            // One imported or handed over since may open what the others did not.
            failures = [:]
        }
        addressKeys = opened.addressKeys
        certificates = opened.certificates
        mailboxKeys = opened.mailboxKeys
        state = opened.isEmpty ? .locked(root: root) : .unlocked
    }

    /// The certificate the server names for the From address, else a current
    /// one of that address. The named one is not judged again: the server
    /// knows which addresses an account sends as, and refuses any other.
    func signingCertificate(named fingerprint: String?, for address: String) -> OwnCertificate? {
        certificates.first {
            $0.fingerprint.caseInsensitiveCompare(fingerprint ?? "") == .orderedSame
        } ?? certificates.first { $0.serves(address) }
    }

    // MARK: - Opening mail

    /// Opened messages, by snapshot id. Memory only, and gone with the keys.
    private var opened: [String: OpenedMail] = [:]
    private var failures: [String: MessageEncryption] = [:]
    private var opening: [String: Task<Void, Never>] = [:]

    /// What is known about one message without doing any work.
    public func state(
        of message: MessageSnapshot, in account: AccountID
    ) -> (MessageEncryption, OpenedMail?) {
        if let mail = opened[message.id] { return (.opened(mail.signature), mail) }
        if let failure = failures[message.id] { return (failure, nil) }
        // Wrapped in its signature, not encrypted: no keys to wait for.
        if message.isEncrypted == false { return (.opening, nil) }
        if message.isSMIME == false, isWaitingForKey(account) { return (.waitingForKey, nil) }
        switch state {
        case .notSetUp, .unavailable: return (.notSetUp, nil)
        case .locked: return (.locked, nil)
        case .unknown, .unlocked: return (.opening, nil)
        }
    }

    /// Opens a message: its raw form from the server, decrypted with every
    /// key on the device, the signature checked against the sender's key.
    public func open(_ message: MessageSnapshot, accountID: AccountID) async {
        if message.isEncrypted, let mail = opened[message.id], mail.signature == .unchecked {
            // Opened while the server could not say who signed it.
            await judge(mail, of: message, accountID: accountID)
            return
        }
        guard opened[message.id] == nil, failures[message.id] == nil,
            state == .unlocked || message.isEncrypted == false,
            message.isSMIME || isWaitingForKey(accountID) == false, let blobID = message.blobID
        else { return }
        if let running = opening[message.id] {
            await running.value
            return
        }
        let task = Task { [client] in
            do {
                let raw = try await client.download(
                    blobID: BlobID(blobID), accountID: accountID, type: "message/rfc822")
                guard message.isEncrypted else {
                    self.takeSigned(raw, of: message)
                    return
                }
                let known =
                    message.isSMIME
                    ? nil : await self.knownKey(of: message.fromAddress, accountID: accountID)
                let signers =
                    self.ownKeys.map(\.key)
                    + [known.flatMap { try? PublicKey(armored: $0.publicKey) }].compactMap(\.self)
                let keys = self.decryptionKeys(for: accountID)
                let identities = self.certificates.map(\.identity)
                let result = await Task.detached(priority: .userInitiated) {
                    Result { () throws(EncryptedMail.Failure) in
                        try EncryptedMail.open(
                            raw, keys: keys, signers: signers, identities: identities)
                    }
                }.value
                switch result {
                case .success(var mail):
                    mail.signature = self.trust(in: mail, known: known)
                    self.opened[message.id] = mail
                    await self.judge(mail, of: message, accountID: accountID)
                case .failure(.noKey): self.failures[message.id] = .noKey
                case .failure(.noCertificate): self.failures[message.id] = .noCertificate
                case .failure(.unsupportedCipher): self.failures[message.id] = .unsupportedCipher
                case .failure: self.failures[message.id] = .failed
                }
            } catch {
                // A network failure is worth another try next time.
                self.logger.error(
                    "Opening \(message.id, privacy: .public): \(error, privacy: .public)")
            }
        }
        opening[message.id] = task
        await task.value
        opening[message.id] = nil
    }

    /// Text that was only wrapped in its S/MIME signature. The server checked
    /// that signature and its word is the one shown, unless what arrived here
    /// does not hold.
    private func takeSigned(_ raw: Data, of message: MessageSnapshot) {
        do {
            opened[message.id] = try EncryptedMail.openSigned(raw)
        } catch {
            failures[message.id] = .failed
        }
    }

    /// What an OpenPGP signature means, by the web's rules: the person's own
    /// key or a contact's they confirmed is verified, the contact's key not
    /// confirmed is not, and any other key where one is known has changed.
    private func trust(
        in mail: OpenedMail, known: ContactKeyLookup.Recipient.Key?
    ) -> OpenedMail.Signature {
        switch mail.signature {
        case .unknownKey: return known == nil ? .unknownKey : .keyChanged
        case .verified:
            let isOwn = ownKeys.contains {
                $0.fingerprint.caseInsensitiveCompare(mail.signingKey ?? "") == .orderedSame
            }
            return isOwn || known?.pinned != false ? .verified : .untrusted
        default: return mail.signature
        }
    }

    /// Asks the server what an intact S/MIME signature means. Without an
    /// answer it stays unchecked, and the next opening asks again.
    private func judge(
        _ mail: OpenedMail, of message: MessageSnapshot, accountID: AccountID
    ) async {
        guard let signer = mail.signer, let certificate = signer.certificate else { return }
        do {
            var builder = RequestBuilder(session: try await client.session())
            let call = builder.add(
                SMIMESignerCheck(
                    accountID: accountID, emailID: EmailID(message.emailID),
                    certificate: certificate.pem, chain: signer.chain.map(\.pem).joined()))
            let answer = try await client.send(builder).result(of: call)
            opened[message.id]?.signature =
                switch answer.state {
                case "valid": .verified
                case "untrusted": .untrusted
                case "key_changed": .keyChanged
                case "invalid": .invalid
                default: .unchecked
                }
        } catch {
            logger.error("ContactKey/smimeSigner failed: \(error, privacy: .public)")
        }
    }

    /// The key plMail keeps for the sender; nil for the person themself.
    private func knownKey(
        of sender: String?, accountID: AccountID
    ) async -> ContactKeyLookup.Recipient.Key? {
        guard let sender, signingKey(for: sender) == nil,
            let from = addressKeys.first(where: \.isActive)?.addresses.first?.email
        else { return nil }
        do {
            var builder = RequestBuilder(session: try await client.session())
            let call = builder.add(
                ContactKeyLookup(accountID: accountID, emails: [sender], from: from, lookup: false))
            return try await client.send(builder).result(of: call).recipients.first?.key
        } catch {
            logger.error("ContactKey/lookup failed: \(error, privacy: .public)")
            return nil
        }
    }

    /// Takes the keys off this device.
    public func forget() {
        vault.forget(server: server)
        addressKeys = []
        certificates = []
        mailboxKeys = []
        opened = [:]
        failures = [:]
        if let keyring { state = .locked(root: keyring.root) }
    }

    private static func open(
        _ keyring: Keyring, userKeys: [Int: [UInt8]], capability: KeysCapability
    ) async -> Opened {
        let purpose = capability.purposes.addressKeyToken
        let certificatePurpose = capability.purposes.smimeKey
        let receivingPurpose = capability.purposes.receivingKeyToken
        return await Task.detached(priority: .userInitiated) {
            let addressKeys = keyring.addressKeys.compactMap { entry -> AddressKey? in
                guard let userKey = userKeys[entry.userKeyId],
                    let token = try? KeyWrapping.open(entry.token, with: userKey, purpose: purpose),
                    let key = unlocked(entry.privateKey, with: token)
                else { return nil }
                return AddressKey(
                    fingerprint: entry.fingerprint.uppercased(), addresses: entry.addresses,
                    isActive: entry.status == "active", key: key, publicKey: entry.publicKey)
            }
            let certificates = (keyring.smimeCertificates ?? []).compactMap {
                entry -> OwnCertificate? in
                guard let certificatePurpose, let userKey = userKeys[entry.userKeyId],
                    let pkcs8 = try? KeyWrapping.open(
                        entry.privateKey, with: userKey, purpose: certificatePurpose),
                    let identity = try? SMIMEIdentity(
                        certificate: entry.certificate, chain: entry.chain ?? "", pkcs8: pkcs8)
                else { return nil }
                return OwnCertificate(
                    fingerprint: entry.fingerprint, addresses: entry.addresses,
                    issuer: entry.issuer,
                    notBefore: entry.notBefore.flatMap { try? Date($0, strategy: .iso8601) },
                    notAfter: entry.notAfter.flatMap { try? Date($0, strategy: .iso8601) },
                    isActive: entry.status == "active", identity: identity)
            }
            return Opened(
                addressKeys: addressKeys, certificates: certificates,
                mailboxKeys: openMailboxKeys(
                    of: keyring, userKeys: userKeys, purpose: receivingPurpose))
        }.value
    }

    /// Three locks deep: the user key opens the receiving key's token, the
    /// receiving key the copy, and what is in the copy the mailbox's key.
    nonisolated static func openMailboxKeys(
        of keyring: Keyring, userKeys: [Int: [UInt8]], purpose: String?
    ) -> [MailboxKey] {
        guard let purpose, let copies = keyring.mailboxKeys, copies.isEmpty == false else {
            return []
        }
        var receiving: [Int: SecretKey] = [:]
        for entry in keyring.receivingKeys ?? [] {
            guard let userKey = userKeys[entry.userKeyId],
                let token = try? KeyWrapping.open(entry.token, with: userKey, purpose: purpose)
            else { continue }
            receiving[entry.id] = unlocked(entry.privateKey, with: token)
        }
        return copies.compactMap { copy in
            // One that does not open is skipped: another may.
            guard let own = receiving[copy.receivingKeyId],
                let wrapped = try? Armor.decode(copy.wrapped),
                let token = try? OpenPGP.decrypt(wrapped, with: [own]).data,
                let key = unlocked(copy.privateKey, with: token)
            else { return nil }
            return MailboxKey(
                accountID: AccountID(String(copy.accountId)), fingerprint: copy.fingerprint,
                isActive: copy.status == "active", key: key, publicKey: copy.publicKey)
        }
    }

    nonisolated private static func unlocked(_ armored: String, with token: [UInt8]) -> SecretKey? {
        guard var key = try? SecretKey(armored: armored),
            (try? key.unlock(passphrase: String(decoding: token, as: UTF8.self))) != nil
        else { return nil }
        return key
    }
}
