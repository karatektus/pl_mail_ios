import Foundation
import JMAPKit
import Observation
import PGPKit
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

    public private(set) var state: State = .unknown
    public private(set) var addressKeys: [AddressKey] = []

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
            addressKeys = await Self.open(
                keyring, userKeys: vault.userKeys(server: server), capability: capability)
            state = addressKeys.isEmpty ? .locked(root: keyring.root) : .unlocked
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
        addressKeys = await Self.open(keyring, userKeys: opened, capability: capability)
        failures = [:]
        state = addressKeys.isEmpty ? .locked(root: keyring.root) : .unlocked
        return true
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
                let signers = await self.signers(for: message.fromAddress, accountID: accountID)
                let keys = self.decryptionKeys
                let result = await Task.detached(priority: .userInitiated) {
                    Result { () throws(EncryptedMail.Failure) in
                        try EncryptedMail.open(raw, keys: keys, signers: signers)
                    }
                }.value
                switch result {
                case .success(let mail): self.opened[message.id] = mail
                case .failure(.noKey): self.failures[message.id] = .noKey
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
        opened = [:]
        failures = [:]
        if let keyring { state = .locked(root: keyring.root) }
    }

    private static func open(
        _ keyring: Keyring, userKeys: [Int: [UInt8]], capability: KeysCapability
    ) async -> [AddressKey] {
        let purpose = capability.purposes.addressKeyToken
        return await Task.detached(priority: .userInitiated) {
            keyring.addressKeys.compactMap { entry -> AddressKey? in
                guard let userKey = userKeys[entry.userKeyId],
                    let token = try? KeyWrapping.open(entry.token, with: userKey, purpose: purpose),
                    var key = try? SecretKey(armored: entry.privateKey),
                    (try? key.unlock(passphrase: String(decoding: token, as: UTF8.self))) != nil
                else { return nil }
                return AddressKey(
                    fingerprint: entry.fingerprint.uppercased(), addresses: entry.addresses,
                    isActive: entry.status == "active", key: key)
            }
        }.value
    }
}
