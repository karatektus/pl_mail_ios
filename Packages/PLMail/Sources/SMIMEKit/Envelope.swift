import CommonCrypto
import CryptoKit
import Foundation
import Security

/// Opening and closing CMS envelopes (RFC 5652 §6, RFC 5083): what an
/// S/MIME-encrypted message is.
public enum CMSEnvelope {
    /// Decrypts a ContentInfo with whichever identity it was encrypted to.
    public static func open(
        _ der: [UInt8], with identities: [SMIMEIdentity]
    ) throws(CMSError) -> [UInt8] {
        let (kind, body) = try CMS.contentInfo(der)
        let isAuthenticated = kind.isOID(OID.authEnvelopedData)
        guard isAuthenticated || kind.isOID(OID.envelopedData) else { throw .malformed }

        let fields = try body.children()
        guard let recipientsAt = fields.firstIndex(where: { $0.tag == DER.setTag }),
            fields.count > recipientsAt + 1
        else { throw .malformed }
        let content = try fields[recipientsAt + 1].children()
        guard content.count >= 3 else { throw .malformed }
        let cipher = try Cipher(content[1])
        let sealed = try content[2].octets()

        // Behind the content of the authenticated kind: attributes that are
        // covered by the tag, if any, and the tag.
        var covered: [UInt8] = []
        var tag: [UInt8] = []
        if isAuthenticated {
            for field in fields.dropFirst(recipientsAt + 2) {
                if field.tag == 0xA1 {
                    covered = [DER.setTag] + (try field.definite()).dropFirst()
                } else if field.tag == DER.octetsTag {
                    tag = Array(field.content)
                }
            }
        }

        // Key transport only: the other kinds are for keys plMail has none of.
        let transports = try fields[recipientsAt].children().filter { $0.tag == DER.sequenceTag }
        var attempts: [(isNamed: Bool, parts: [DERNode], identity: SMIMEIdentity)] = []
        for transport in transports {
            let parts = try transport.children()
            guard parts.count >= 4 else { continue }
            for identity in identities {
                attempts.append((identity.certificate.isNamed(by: parts[1]), parts, identity))
            }
        }
        // The certificate it names first, then every key against every
        // recipient: a certificate renewed with the same key still opens
        // what was sent to the old one.
        for attempt in attempts.filter(\.isNamed) + attempts.filter({ $0.isNamed == false }) {
            guard let privateKey = attempt.identity.privateKey,
                let key = KeyTransport.unwrap(
                    try attempt.parts[3].octets(), algorithm: attempt.parts[2], with: privateKey),
                key.count == cipher.keyLength
            else { continue }
            if let clear = cipher.open(sealed, key: key, tag: tag, covered: covered) {
                return clear
            }
        }
        throw .noKey
    }

    /// Encrypts to every certificate: AES-256-CBC with the key wrapped by RSA
    /// PKCS#1 v1.5, which Outlook, Thunderbird and Apple Mail all open.
    public static func seal(
        _ content: [UInt8], to certificates: [Certificate]
    ) throws(CMSError) -> [UInt8] {
        let key = random(32)
        let iv = random(16)
        var recipients: [[UInt8]] = []
        var done: Set<String> = []
        for certificate in certificates where done.insert(certificate.fingerprint).inserted {
            guard let publicKey = certificate.publicKey,
                SecKeyIsAlgorithmSupported(publicKey, .encrypt, .rsaEncryptionPKCS1),
                let wrapped = SecKeyCreateEncryptedData(
                    publicKey, .rsaEncryptionPKCS1, Data(key) as CFData, nil)
            else { throw .unsupported }
            recipients.append(
                DER.sequence(
                    DER.integer(0), certificate.issuerAndSerial,
                    DER.sequence(DER.oid(OID.rsaEncryption), DER.null),
                    DER.octets(Array(wrapped as Data))))
        }
        guard recipients.isEmpty == false,
            let sealed = Cipher.crypt(
                content, key: key, iv: iv, algorithm: kCCAlgorithmAES, encrypt: true)
        else { throw .unsupported }
        return CMS.contentInfo(
            OID.envelopedData,
            DER.sequence(
                DER.integer(0), DER.set(recipients),
                DER.sequence(
                    DER.oid(OID.data),
                    DER.sequence(DER.oid(OID.aes256CBC), DER.octets(iv)),
                    DER.value(0x80, sealed))))
    }

    private static func random(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }
}

enum CMS {
    /// The outermost layer of every CMS message: a type, and that type's body.
    static func contentInfo(_ der: [UInt8]) throws(CMSError) -> (kind: DERNode, body: DERNode) {
        let parts = try DERNode(der).children()
        guard parts.count == 2, parts[0].tag == DER.oidTag, let body = try parts[1].children().first
        else { throw .malformed }
        return (parts[0], body)
    }

    static func contentInfo(_ kind: [UInt8], _ body: [UInt8]) -> [UInt8] {
        DER.sequence(DER.oid(kind), DER.value(0xA0, body))
    }
}

/// The cipher a message's content is under.
private struct Cipher {
    enum Mode {
        case cbc(Int)
        case gcm
    }

    var mode: Mode
    var keyLength: Int
    var iv: [UInt8]

    init(_ algorithm: DERNode) throws(CMSError) {
        let parts = try algorithm.children()
        guard let kind = parts.first else { throw .malformed }
        let known: [([UInt8], Mode, Int)] = [
            (OID.aes128CBC, .cbc(kCCAlgorithmAES), 16), (OID.aes192CBC, .cbc(kCCAlgorithmAES), 24),
            (OID.aes256CBC, .cbc(kCCAlgorithmAES), 32), (OID.aes128GCM, .gcm, 16),
            (OID.aes192GCM, .gcm, 24), (OID.aes256GCM, .gcm, 32),
            // Old Outlook still sends these two.
            (OID.tripleDES, .cbc(kCCAlgorithm3DES), 24), (OID.rc2, .cbc(kCCAlgorithmRC2), 16),
        ]
        guard let found = known.first(where: { kind.isOID($0.0) }) else { throw .unsupported }
        guard parts.count >= 2 else { throw .malformed }
        mode = found.1
        keyLength = found.2
        if kind.isOID(OID.rc2) {
            // RFC 3370 §5.2 numbers the strengths; the system's RC2 always
            // uses the whole key, which these three are.
            let fields = try parts[1].children()
            let strengths = [58: 16, 120: 8, 160: 5]
            guard fields.count == 2, let version = fields[0].smallInteger,
                let length = strengths[version]
            else { throw .unsupported }
            keyLength = length
            iv = try fields[1].octets()
        } else if case .gcm = mode {
            guard let nonce = try parts[1].children().first else { throw .malformed }
            iv = try nonce.octets()
        } else {
            iv = try parts[1].octets()
        }
        if case .cbc(let algorithm) = mode {
            guard iv.count == (algorithm == kCCAlgorithmAES ? 16 : 8) else { throw .malformed }
        }
    }

    func open(_ sealed: [UInt8], key: [UInt8], tag: [UInt8], covered: [UInt8]) -> [UInt8]? {
        switch mode {
        case .cbc(let algorithm):
            return Self.crypt(sealed, key: key, iv: iv, algorithm: algorithm, encrypt: false)
        case .gcm:
            guard let nonce = try? AES.GCM.Nonce(data: iv),
                let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: sealed, tag: tag),
                let clear = try? AES.GCM.open(
                    box, using: SymmetricKey(data: key), authenticating: covered)
            else { return nil }
            return Array(clear)
        }
    }

    static func crypt(
        _ data: [UInt8], key: [UInt8], iv: [UInt8], algorithm: Int, encrypt: Bool
    ) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: data.count + 32)
        var written = 0
        let status = CCCrypt(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(algorithm),
            CCOptions(kCCOptionPKCS7Padding), key, key.count, iv, data, data.count, &out,
            out.count, &written)
        guard status == kCCSuccess else { return nil }
        return Array(out.prefix(written))
    }
}

/// The two ways RSA wraps a content key.
private enum KeyTransport {
    static func unwrap(
        _ wrapped: [UInt8], algorithm: DERNode, with key: SecKey
    ) -> [UInt8]? {
        guard let parts = try? algorithm.children(), let kind = parts.first else { return nil }
        if kind.isOID(OID.rsaEncryption) {
            return decrypt(wrapped, with: key, .rsaEncryptionPKCS1)
        }
        guard kind.isOID(OID.rsaOAEP), let parameters = OAEP(parts.dropFirst().first),
            let block = decrypt(wrapped, with: key, .rsaEncryptionRaw)
        else { return nil }
        let size = SecKeyGetBlockSize(key)
        guard block.count <= size else { return nil }
        return parameters.unpad([UInt8](repeating: 0, count: size - block.count) + block)
    }

    private static func decrypt(
        _ bytes: [UInt8], with key: SecKey, _ algorithm: SecKeyAlgorithm
    ) -> [UInt8]? {
        SecKeyCreateDecryptedData(key, algorithm, Data(bytes) as CFData, nil).map {
            Array($0 as Data)
        }
    }

    /// OAEP (RFC 8017 §7.1.2), by hand because senders may use one hash for
    /// the label and another for the mask, which the system's does not.
    struct OAEP {
        var hash = Digest.sha1
        var maskHash = Digest.sha1
        var label: [UInt8] = []

        init?(_ parameters: DERNode?) {
            guard let parameters, parameters.tag == DER.sequenceTag else { return }
            guard let fields = try? parameters.children() else { return nil }
            for field in fields {
                guard let algorithm = try? field.children().first?.children(),
                    let kind = algorithm.first
                else { return nil }
                switch field.tag {
                case 0xA0:
                    guard let digest = Digest(kind) else { return nil }
                    hash = digest
                case 0xA1:
                    guard algorithm.count == 2, let inner = try? algorithm[1].children().first,
                        let digest = Digest(inner)
                    else { return nil }
                    maskHash = digest
                case 0xA2:
                    label = algorithm.count == 2 ? ((try? algorithm[1].octets()) ?? []) : []
                default: return nil
                }
            }
        }

        func unpad(_ block: [UInt8]) -> [UInt8]? {
            let length = hash.length
            guard block.count >= 2 * length + 2 else { return nil }
            let maskedSeed = Array(block[1..<1 + length])
            let maskedData = Array(block[(1 + length)...])
            let seed = zip(maskedSeed, mask(maskedData, length)).map { $0 ^ $1 }
            let data = zip(maskedData, mask(seed, maskedData.count)).map { $0 ^ $1 }
            guard block[0] == 0, Array(data.prefix(length)) == hash.of(label),
                let end = data[length...].firstIndex(where: { $0 != 0 }), data[end] == 1
            else { return nil }
            return Array(data[(end + 1)...])
        }

        private func mask(_ seed: [UInt8], _ count: Int) -> [UInt8] {
            var out: [UInt8] = []
            var counter: UInt32 = 0
            while out.count < count {
                out += maskHash.of(seed + withUnsafeBytes(of: counter.bigEndian) { Array($0) })
                counter += 1
            }
            return Array(out.prefix(count))
        }
    }
}
