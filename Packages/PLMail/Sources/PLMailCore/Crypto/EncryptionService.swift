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
        var isEmpty: Bool { addressKeys.isEmpty && certificates.isEmpty }
    }

    public private(set) var state: State = .unknown
    public private(set) var addressKeys: [AddressKey] = []
    public private(set) var certificates: [OwnCertificate] = []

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

    /// Every opened key, retired ones too: old mail was encrypted to them.
    public var decryptionKeys: [SecretKey] { addressKeys.map(\.key) }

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
        if certificates.map(\.fingerprint) != opened.certificates.map(\.fingerprint) {
            // One imported since may open what the others did not.
            failures = [:]
        }
        addressKeys = opened.addressKeys
        certificates = opened.certificates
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
    public func state(of message: MessageSnapshot) -> (MessageEncryption, OpenedMail?) {
        if let mail = opened[message.id] { return (.opened(mail.signature), mail) }
        if let failure = failures[message.id] { return (failure, nil) }
        switch state {
        case .notSetUp, .unavailable: return (.notSetUp, nil)
        case .locked: return (.locked, nil)
        case .unknown, .unlocked: return (.opening, nil)
        }
    }

    /// Opens a message: its raw form from the server, decrypted with every
    /// key on the device, the signature checked against the sender's key.
    public func open(_ message: MessageSnapshot, accountID: AccountID) async {
        if let mail = opened[message.id], mail.signature == .unchecked {
            // Opened while the server could not say who signed it.
            await judge(mail, of: message, accountID: accountID)
            return
        }
        guard opened[message.id] == nil, failures[message.id] == nil, state == .unlocked,
            let blobID = message.blobID
        else { return }
        if let running = opening[message.id] {
            await running.value
            return
        }
        let task = Task { [client] in
            do {
                let raw = try await client.download(
                    blobID: BlobID(blobID), accountID: accountID, type: "message/rfc822")
                let signers =
                    message.isSMIME
                    ? [] : await self.signers(for: message.fromAddress, accountID: accountID)
                let keys = self.decryptionKeys
                let identities = self.certificates.map(\.identity)
                let result = await Task.detached(priority: .userInitiated) {
                    Result { () throws(EncryptedMail.Failure) in
                        try EncryptedMail.open(
                            raw, keys: keys, signers: signers, identities: identities)
                    }
                }.value
                switch result {
                case .success(let mail):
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

    /// The keys a signature may be checked against: the user's own and the
    /// one plMail keeps for the sender.
    private func signers(for sender: String?, accountID: AccountID) async -> [PublicKey] {
        var keys = addressKeys.map(\.key.publicKey)
        guard let sender, signingKey(for: sender) == nil,
            let from = addressKeys.first(where: \.isActive)?.addresses.first?.email
        else { return keys }
        do {
            var builder = RequestBuilder(session: try await client.session())
            let call = builder.add(
                ContactKeyLookup(accountID: accountID, emails: [sender], from: from, lookup: false))
            let result = try await client.send(builder).result(of: call)
            for recipient in result.recipients {
                if let armored = recipient.key?.publicKey,
                    let key = try? PublicKey(armored: armored)
                {
                    keys.append(key)
                }
            }
        } catch {
            logger.error("ContactKey/lookup failed: \(error, privacy: .public)")
        }
        return keys
    }

    /// Takes the keys off this device.
    public func forget() {
        vault.forget(server: server)
        addressKeys = []
        certificates = []
        opened = [:]
        failures = [:]
        if let keyring { state = .locked(root: keyring.root) }
    }

    private static func open(
        _ keyring: Keyring, userKeys: [Int: [UInt8]], capability: KeysCapability
    ) async -> Opened {
        let purpose = capability.purposes.addressKeyToken
        let certificatePurpose = capability.purposes.smimeKey
        return await Task.detached(priority: .userInitiated) {
            let addressKeys = keyring.addressKeys.compactMap { entry -> AddressKey? in
                guard let userKey = userKeys[entry.userKeyId],
                    let token = try? KeyWrapping.open(entry.token, with: userKey, purpose: purpose),
                    var key = try? SecretKey(armored: entry.privateKey),
                    (try? key.unlock(passphrase: String(decoding: token, as: UTF8.self))) != nil
                else { return nil }
                return AddressKey(
                    fingerprint: entry.fingerprint.uppercased(), addresses: entry.addresses,
                    isActive: entry.status == "active", key: key)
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
            return Opened(addressKeys: addressKeys, certificates: certificates)
        }.value
    }
}
