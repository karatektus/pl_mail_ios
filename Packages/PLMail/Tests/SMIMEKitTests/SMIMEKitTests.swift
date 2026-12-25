import Foundation
import Testing

@testable import SMIMEKit

/// What OpenSSL wrote (Tools/smime-vectors/make.sh), read here, and what this
/// writes, read back.
@Suite("S/MIME")
struct SMIMEKitTests {
    private func bytes(_ name: String) throws -> [UInt8] {
        let url = try #require(
            Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return Array(try Data(contentsOf: url))
    }

    private func pem(_ name: String) throws -> String {
        String(decoding: try bytes(name), as: UTF8.self)
    }

    private func own() throws -> SMIMEIdentity {
        try SMIMEIdentity(certificate: try pem("own.pem"), chain: "", pkcs8: try bytes("own.pkcs8"))
    }

    @Test("A certificate names its addresses, and its fingerprint is the DER's SHA-256")
    func certificate() throws {
        let certificate = try #require(Certificate.all(pem: try pem("contact.pem")).first)
        #expect(certificate.addresses == ["sender@e2e.test"])
        #expect(certificate.fingerprint.count == 64)
        #expect(Certificate.all(pem: certificate.pem) == [certificate])
        #expect(Certificate.all(pem: "nothing of the kind").isEmpty)
    }

    @Test(
        "Envelopes open",
        arguments: [
            "aes256", "streamed", "keyid", "gcm", "des3", "rc2", "oaep", "oaep-mixed",
        ])
    func opens(name: String) throws {
        #expect(
            try CMSEnvelope.open(try bytes("\(name).der"), with: [try own()]) == bytes("plain.txt"))
    }

    @Test("An envelope for somebody else does not open, and an unknown cipher says so")
    func refuses() throws {
        let identity = try own()
        let other = try bytes("other.der")
        #expect(throws: CMSError.noKey) { try CMSEnvelope.open(other, with: [identity]) }
        let camellia = try bytes("camellia.der")
        #expect(throws: CMSError.unsupported) { try CMSEnvelope.open(camellia, with: [identity]) }
        let signed = try bytes("opaque.der")
        #expect(throws: CMSError.malformed) { try CMSEnvelope.open(signed, with: [identity]) }
    }

    @Test("A changed authenticated envelope does not open")
    func changedGCM() throws {
        var der = try bytes("gcm.der")
        der[der.count - 1] ^= 1
        let identity = try own()
        #expect(throws: CMSError.noKey) { try CMSEnvelope.open(der, with: [identity]) }
    }

    @Test("Detached signatures hold", arguments: ["detached", "pss", "noattr", "ecdsa"])
    func signatures(name: String) throws {
        let content = try bytes("plain.txt")
        let signature = try CMSSignature.check(try bytes("\(name).der"), over: content)
        #expect(signature.isIntact)
        let signer = name == "ecdsa" ? "curve" : "contact"
        #expect(signature.certificate == Certificate.all(pem: try pem("\(signer).pem")).first)
        #expect(signature.chain.count == (name == "detached" ? 1 : 0))

        let changed = try CMSSignature.check(try bytes("\(name).der"), over: content + [0x20])
        #expect(changed.isIntact == false)
    }

    @Test("A signature around its content gives the content")
    func opaque() throws {
        let signature = try CMSSignature.check(try bytes("opaque.der"))
        #expect(signature.isIntact)
        #expect(try signature.content == bytes("plain.txt"))
    }

    @Test("Without the signer's certificate nothing is known to be intact")
    func noCertificate() throws {
        let signature = try CMSSignature.check(
            try bytes("nocerts.der"), over: try bytes("plain.txt"))
        #expect(signature.isIntact == false)
        #expect(signature.certificate == nil)
    }

    @Test("What is sealed and signed here opens and holds here")
    func roundTrip() throws {
        let identity = try own()
        let contact = try #require(Certificate.all(pem: try pem("contact.pem")).first)
        let content = Array("Hello".utf8)
        let sealed = try CMSEnvelope.seal(content, to: [contact, identity.certificate, contact])
        #expect(try CMSEnvelope.open(sealed, with: [identity]) == content)

        let signature = try CMSSignature.check(
            try CMSSignature.sign(content, as: identity), over: content)
        #expect(signature.isIntact)
        #expect(signature.certificate == identity.certificate)

        let curve = Certificate.all(pem: try pem("curve.pem"))
        #expect(throws: CMSError.unsupported) { try CMSEnvelope.seal(content, to: curve) }
    }

    @Test("Nothing cut short or nested without end brings it down")
    func hostile() throws {
        let identity = try own()
        for name in ["aes256.der", "streamed.der", "gcm.der"] {
            let whole = try bytes(name)
            for length in 0..<whole.count {
                #expect(throws: CMSError.self) {
                    try CMSEnvelope.open(Array(whole[..<length]), with: [identity])
                }
            }
        }
        let signed = try bytes("opaque.der")
        for length in 0..<signed.count {
            #expect(throws: CMSError.self) { try CMSSignature.check(Array(signed[..<length])) }
        }
        let nested = Array(repeating: [0x30, 0x80] as [UInt8], count: 100_000).flatMap(\.self)
        #expect(throws: CMSError.malformed) { try DERNode(nested) }
    }
}
