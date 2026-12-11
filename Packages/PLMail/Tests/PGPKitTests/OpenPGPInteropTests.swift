import Foundation
import Testing

@testable import PGPKit

/// Against openpgp.js 6.3.2, the library plMail's web uses: keys and messages
/// it made (Fixtures, from scratchpad vectors.mjs) open here, and what this
/// makes opens there (`PGP_EXPORT_DIR` writes it out for the check).
@Suite("OpenPGP interop")
struct OpenPGPInteropTests {
    private func fixture(_ name: String) throws -> String {
        let url = try #require(
            Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func unlocked(_ name: String) throws -> SecretKey {
        var key = try SecretKey(armored: try fixture("\(name).private.asc"))
        try key.unlock(passphrase: "tok")
        return key
    }

    private var plaintext: [UInt8] { get throws { Array(try fixture("plaintext.txt").utf8) } }

    @Test("A web key unlocks, and only with its passphrase")
    func unlock() throws {
        var key = try SecretKey(armored: try fixture("a.private.asc"))
        #expect(throws: PGPError.wrongPassphrase) { try key.unlock(passphrase: "nope") }
        try key.unlock(passphrase: "tok")
        #expect(key.primaryFingerprint.count == 40)
        #expect(try PublicKey(armored: try fixture("a.public.asc")).encryptionKey() != nil)
    }

    @Test("Curve25519, signed by the same key")
    func curve25519() throws {
        let a = try unlocked("a")
        let result = try OpenPGP.decrypt(
            try Armor.decode(try fixture("to-a-signed-a.asc")), with: [a],
            signers: [try PublicKey(armored: try fixture("a.public.asc"))])
        #expect(result.data == (try plaintext))
        #expect(result.signature == .valid(fingerprint: a.primaryFingerprint))
    }

    @Test("ZLIB-compressed, signed with ECDSA P-256")
    func zlibECDSA() throws {
        let b = try PublicKey(armored: try fixture("b.public.asc"))
        let result = try OpenPGP.decrypt(
            try Armor.decode(try fixture("to-a-signed-b-zlib.asc")), with: [try unlocked("a")],
            signers: [b])
        #expect(result.data == (try plaintext))
        #expect(result.signature == .valid(fingerprint: b.primary.fingerprintHex))
    }

    @Test("To a P-256 key, ZIP-compressed, signed with RSA")
    func p256RSA() throws {
        let r = try PublicKey(armored: try fixture("r.public.asc"))
        let result = try OpenPGP.decrypt(
            try Armor.decode(try fixture("to-b-signed-r-zip.asc")), with: [try unlocked("b")],
            signers: [r])
        #expect(result.data == (try plaintext))
        #expect(result.signature == .valid(fingerprint: r.primary.fingerprintHex))
    }

    @Test("A hidden recipient is found by trying the keys")
    func hidden() throws {
        let result = try OpenPGP.decrypt(
            try Armor.decode(try fixture("to-a-hidden.asc")),
            with: [try unlocked("b"), try unlocked("a")])
        #expect(result.data == (try plaintext))
        #expect(result.signature == .none)
    }

    @Test("A signer not given is named, not trusted")
    func unknownSigner() throws {
        let result = try OpenPGP.decrypt(
            try Armor.decode(try fixture("to-a-signed-a.asc")), with: [try unlocked("a")])
        guard case .unknownKey = result.signature else {
            Issue.record("Expected an unknown key, got \(result.signature)")
            return
        }
    }

    @Test("A changed byte fails the integrity check")
    func tampered() throws {
        var bytes = try Armor.decode(try fixture("to-a-signed-a.asc"))
        bytes[bytes.count - 5] ^= 1
        #expect(throws: PGPError.integrity) {
            try OpenPGP.decrypt(bytes, with: [try unlocked("a")])
        }
    }

    @Test("A message for someone else is not opened")
    func notForUs() throws {
        #expect(throws: PGPError.noMatchingKey) {
            try OpenPGP.decrypt(
                try Armor.decode(try fixture("to-r-only.asc")), with: [try unlocked("a")])
        }
    }

    @Test("What this encrypts and signs opens here, to every kind of key")
    func roundTrip() throws {
        let a = try unlocked("a")
        let recipients = try ["a", "b", "r"].map {
            try PublicKey(armored: try fixture("\($0).public.asc"))
        }
        let armored = try OpenPGP.encrypt(try plaintext, to: recipients, signedBy: a)
        for name in ["a", "b"] {
            let result = try OpenPGP.decrypt(
                try Armor.decode(armored), with: [try unlocked(name)], signers: [a.publicKey])
            #expect(result.data == (try plaintext))
            #expect(result.signature == .valid(fingerprint: a.primaryFingerprint))
        }
        let hidden = try OpenPGP.encrypt(try plaintext, to: [recipients[0]], hideRecipients: true)
        #expect(try OpenPGP.decrypt(try Armor.decode(hidden), with: [a]).data == (try plaintext))

        if let directory = ProcessInfo.processInfo.environment["PGP_EXPORT_DIR"] {
            try armored.write(
                toFile: "\(directory)/from-swift.asc", atomically: true, encoding: .utf8)
            try hidden.write(
                toFile: "\(directory)/from-swift-hidden.asc", atomically: true, encoding: .utf8)
        }
    }
}
