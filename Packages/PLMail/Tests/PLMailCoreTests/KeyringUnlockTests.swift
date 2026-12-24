import Foundation
import JMAPKit
import PGPKit
import Testing

@testable import PLMailCore

/// A keyring the web made (a seeded test user on a local server, password =
/// its address): the password opens the user key, the user key the address
/// key's token, the token the OpenPGP key.
@Suite("Keyring unlock")
struct KeyringUnlockTests {
    private func keyring() throws -> Keyring {
        try JSONDecoder().decode(Keyring.self, from: Fixture.data("keyring.json"))
    }

    @Test("The password opens the chain down to the OpenPGP key")
    func chain() throws {
        let keyring = try keyring()
        let kdf = try #require(keyring.rootKdf)
        let salt = try #require(kdf.salt)
        let wrapped = try #require(keyring.userKeys.first).wrapped
        let wrapKey = try #require(
            KeyWrapping.wrapKey(
                secret: "e2e@plmail.test", salt: salt, iterations: kdf.iterations,
                info: "plmail/user-key-wrap"))
        let userKey = try KeyWrapping.open(wrapped, with: wrapKey, purpose: "plmail/user-key")
        #expect(userKey.count == 32)

        let entry = try #require(keyring.addressKeys.first)
        let token = try KeyWrapping.open(
            entry.token, with: userKey, purpose: "plmail/address-key-token")
        var key = try SecretKey(armored: entry.privateKey)
        try key.unlock(passphrase: String(decoding: token, as: UTF8.self))
        #expect(key.primaryFingerprint == entry.fingerprint.uppercased())
    }

    /// A member of a shared mailbox (#45): the user key opens their receiving
    /// key, that the copy, and what is in it the mailbox's key.
    @Test("A member's copy opens the mailbox's key, which opens its mail")
    func mailboxKey() throws {
        let keyring = try JSONDecoder().decode(
            Keyring.self, from: Fixture.data("keyring-member.json"))
        let kdf = try #require(keyring.rootKdf)
        let salt = try #require(kdf.salt)
        let entry = try #require(keyring.userKeys.first)
        let wrapKey = try #require(
            KeyWrapping.wrapKey(
                secret: "smime@plmail.test", salt: salt, iterations: kdf.iterations,
                info: "plmail/user-key-wrap"))
        let userKey = try KeyWrapping.open(entry.wrapped, with: wrapKey, purpose: "plmail/user-key")

        let keys = EncryptionService.openMailboxKeys(
            of: keyring, userKeys: [entry.id: userKey], purpose: "plmail/receiving-key-token")
        let mailbox = try #require(keys.first)
        #expect(mailbox.accountID == AccountID("5"))
        #expect(mailbox.isActive)

        let raw = try Fixture.data("sealed-as-mailbox.eml")
        let inner = try EncryptedMail.inner(of: raw, keys: [mailbox.key], identities: [])
        #expect(String(decoding: inner, as: UTF8.self).contains("Subject: Desk 3961"))

        // Without the purpose (an older server), or with another's user key.
        #expect(
            EncryptionService.openMailboxKeys(
                of: keyring, userKeys: [entry.id: userKey], purpose: nil
            ).isEmpty)
        #expect(
            EncryptionService.openMailboxKeys(
                of: keyring, userKeys: [entry.id: [UInt8](repeating: 1, count: 32)],
                purpose: "plmail/receiving-key-token"
            ).isEmpty)
    }

    @Test("A wrong password opens nothing")
    func wrong() throws {
        let keyring = try keyring()
        let kdf = try #require(keyring.rootKdf)
        let salt = try #require(kdf.salt)
        let wrapped = try #require(keyring.userKeys.first).wrapped
        let wrapKey = try #require(
            KeyWrapping.wrapKey(
                secret: "not it", salt: salt, iterations: kdf.iterations,
                info: "plmail/user-key-wrap"))
        #expect(throws: KeyWrapping.Failure.doesNotOpen) {
            try KeyWrapping.open(wrapped, with: wrapKey, purpose: "plmail/user-key")
        }
    }

    @Test("Sealing and opening agree, and the purpose is bound")
    func seal() throws {
        let key = [UInt8](repeating: 7, count: 32)
        let sealed = try KeyWrapping.seal([1, 2, 3], with: key, purpose: "a")
        #expect(try KeyWrapping.open(sealed, with: key, purpose: "a") == [1, 2, 3])
        #expect(throws: KeyWrapping.Failure.doesNotOpen) {
            try KeyWrapping.open(sealed, with: key, purpose: "b")
        }
    }
}
