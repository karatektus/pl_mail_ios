import Compression
import CryptoKit
import Foundation
import Security

/// What decrypting a message gave.
public struct DecryptedMessage: Sendable {
    /// The literal data: for PGP/MIME, the inner MIME entity.
    public let data: [UInt8]
    /// What the signatures inside said, checked against `signers`.
    public let signature: SignatureResult
}

/// The outcome of checking a message's inline signatures.
public enum SignatureResult: Sendable, Equatable {
    /// Not signed.
    case none
    /// Signed by the key with this fingerprint, and intact.
    case valid(fingerprint: String)
    /// Signed by a key not among the ones given; the key id, in hex.
    case unknownKey(keyID: String)
    /// Signed, and it does not hold.
    case invalid
}

public enum OpenPGP {
    // MARK: - Decrypt

    /// Decrypts a message to one of `keys` (unlocked), checking any inline
    /// signature against `signers`.
    public static func decrypt(
        _ message: [UInt8], with keys: [SecretKey], signers: [PublicKey] = []
    ) throws -> DecryptedMessage {
        let packets = try Packet.parse(message)
        let parts = keys.flatMap(\.packets).filter { $0.isLocked == false }
        var sessionKey: (SymmetricAlgorithm, [UInt8])?
        for packet in packets where packet.tag == Packet.Tag.publicKeyEncryptedSessionKey.rawValue {
            if let found = try? Self.sessionKey(from: packet.body, keys: parts) {
                sessionKey = found
                break
            }
        }
        guard let sessionKey else { throw PGPError.noMatchingKey }
        guard
            let encrypted = packets.first(where: {
                $0.tag == Packet.Tag.encryptedProtectedData.rawValue
            })
        else {
            if packets.contains(where: { $0.tag == Packet.Tag.symmetricallyEncryptedData.rawValue })
            {
                throw PGPError.unsupported("encryption without integrity protection")
            }
            throw PGPError.malformed("no encrypted data")
        }
        let inner = try decryptProtected(encrypted.body, algorithm: sessionKey.0, key: sessionKey.1)
        return try readContent(inner, signers: signers)
    }

    private static func sessionKey(
        from body: [UInt8], keys: [SecretKeyPacket]
    ) throws -> (SymmetricAlgorithm, [UInt8]) {
        var reader = ByteReader(body)
        guard try reader.u8() == 3 else { throw PGPError.unsupported("PKESK version") }
        let keyID = try reader.take(8)
        let algorithm = try reader.u8()
        let rest = reader.rest()
        let wildcard = keyID.allSatisfy { $0 == 0 }
        for key in keys where wildcard || key.publicKey.keyID == keyID {
            guard key.publicKey.algorithm?.rawValue == algorithm else { continue }
            if let found = try? decryptSessionKey(rest, with: key) { return found }
        }
        throw PGPError.noMatchingKey
    }

    private static func decryptSessionKey(
        _ bytes: [UInt8], with key: SecretKeyPacket
    ) throws -> (SymmetricAlgorithm, [UInt8]) {
        var reader = ByteReader(bytes)
        switch (key.publicKey.material, key.secret) {
        case (.ecdh(let curve, let oid, _, let kdfHash, let kdfCipher), let secret?):
            let ephemeral = try reader.mpi()
            let wrapped = try reader.take(Int(try reader.u8()))
            let shared = try ECDH.shared(curve: curve, secret: secret, ephemeral: ephemeral)
            let kek = ECDH.kdf(
                shared, oid: oid, hash: kdfHash, cipher: kdfCipher,
                fingerprint: key.publicKey.fingerprint)
            let padded = try Primitives.unwrap(wrapped, with: kek)
            guard let pad = padded.last, pad >= 1, pad <= 8, Int(pad) <= padded.count else {
                throw PGPError.noMatchingKey
            }
            return try splitSessionKey(Array(padded.dropLast(Int(pad))))
        case (.rsa, .rsa?):
            // plMail makes Curve25519 keys; an imported RSA key decrypts on the web.
            throw PGPError.unsupported("RSA decryption")
        default:
            throw PGPError.unsupported("session key algorithm")
        }
    }

    private static func splitSessionKey(_ bytes: [UInt8]) throws -> (SymmetricAlgorithm, [UInt8]) {
        guard bytes.count >= 3 else { throw PGPError.noMatchingKey }
        let algorithm = try SymmetricAlgorithm(id: bytes[0])
        let key = Array(bytes[1..<bytes.count - 2])
        guard key.count == algorithm.keyLength, Primitives.checksum(key) == Array(bytes.suffix(2))
        else {
            throw PGPError.noMatchingKey
        }
        return (algorithm, key)
    }

    private static func decryptProtected(
        _ body: [UInt8], algorithm: SymmetricAlgorithm, key: [UInt8]
    ) throws -> [UInt8] {
        guard body.first == 1 else {
            throw PGPError.unsupported("SEIPD version \(body.first ?? 0)")
        }
        let block = SymmetricAlgorithm.blockSize
        let clear = try Primitives.cfb(
            Array(body.dropFirst()), key: key, iv: [UInt8](repeating: 0, count: block),
            encrypt: false)
        guard clear.count >= block + 2 + 22 else { throw PGPError.integrity }
        guard clear[block - 2] == clear[block], clear[block - 1] == clear[block + 1] else {
            throw PGPError.noMatchingKey
        }
        let mdc = Array(clear.suffix(22))
        guard mdc[0] == 0xD3, mdc[1] == 0x14 else { throw PGPError.integrity }
        let covered = Array(clear.dropLast(20))
        guard HashAlgorithm.sha1.digest(covered) == Array(mdc.suffix(20)) else {
            throw PGPError.integrity
        }
        return Array(clear[(block + 2)..<(clear.count - 22)])
    }

    private static func readContent(
        _ bytes: [UInt8], signers: [PublicKey]
    ) throws -> DecryptedMessage {
        var packets = try Packet.parse(bytes)
        if let compressed = packets.first, compressed.tag == Packet.Tag.compressedData.rawValue {
            packets = try Packet.parse(try inflate(compressed.body))
        }
        guard let literal = packets.first(where: { $0.tag == Packet.Tag.literalData.rawValue })
        else {
            throw PGPError.malformed("no literal data")
        }
        var reader = ByteReader(literal.body)
        _ = try reader.u8()
        _ = try reader.take(Int(try reader.u8()))
        _ = try reader.u32()
        let data = reader.rest()

        let signatures = packets.filter { $0.tag == Packet.Tag.signature.rawValue }
            .compactMap { try? Signature(body: $0.body) }
            .filter { $0.type == 0x00 || $0.type == 0x01 }
        guard let signature = signatures.first else {
            return DecryptedMessage(data: data, signature: .none)
        }
        let keyID = signature.issuerKeyID ?? []
        let candidates = signers.flatMap { signer in
            signer.verificationKeys.map { (signer.primary.fingerprintHex, $0) }
        }
        .filter { keyID.isEmpty || $0.1.keyID == keyID }
        guard candidates.isEmpty == false else {
            return DecryptedMessage(
                data: data,
                signature: .unknownKey(keyID: keyID.map { String(format: "%02X", $0) }.joined()))
        }
        for (fingerprint, key) in candidates where signature.verify(document: data, with: key) {
            return DecryptedMessage(data: data, signature: .valid(fingerprint: fingerprint))
        }
        return DecryptedMessage(data: data, signature: .invalid)
    }

    private static func inflate(_ body: [UInt8]) throws -> [UInt8] {
        guard let algorithm = body.first else { throw PGPError.malformed("compressed data") }
        switch algorithm {
        case 0: return Array(body.dropFirst())
        case 1: return try rawInflate(Array(body.dropFirst()))
        case 2:
            // ZLIB: a two-octet header before the deflate stream, a checksum after.
            guard body.count > 3 else { throw PGPError.malformed("zlib") }
            return try rawInflate(Array(body.dropFirst(3)))
        default: throw PGPError.unsupported("compression \(algorithm)")
        }
    }

    /// Raw deflate, into a buffer that doubles until the output fits: a
    /// full buffer may have cut the output short.
    private static func rawInflate(_ input: [UInt8]) throws -> [UInt8] {
        guard input.isEmpty == false else { return [] }
        var capacity = max(input.count * 4, 4_096)
        while capacity <= 1 << 30 {
            var output = [UInt8](repeating: 0, count: capacity)
            let written = output.withUnsafeMutableBufferPointer { target in
                input.withUnsafeBufferPointer { source in
                    guard let targetBase = target.baseAddress, let sourceBase = source.baseAddress
                    else {
                        return 0
                    }
                    return compression_decode_buffer(
                        targetBase, capacity, sourceBase, source.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard written > 0 else { throw PGPError.malformed("deflate") }
            if written < capacity { return Array(output.prefix(written)) }
            capacity *= 2
        }
        throw PGPError.malformed("deflate output too large")
    }

    // MARK: - Encrypt

    /// Encrypts `data` to every recipient's encryption key, signed by
    /// `signer` (unlocked) when given. `hideRecipients` writes wildcard key
    /// ids, for mail with Bcc. Armored.
    public static func encrypt(
        _ data: [UInt8], to recipients: [PublicKey], signedBy signer: SecretKey? = nil,
        hideRecipients: Bool = false, date: Date = .now
    ) throws -> String {
        let sessionKey = randomBytes(SymmetricAlgorithm.aes256.keyLength)
        var seen: Set<[UInt8]> = []
        var packets: [Packet] = []
        for recipient in recipients {
            guard let key = recipient.encryptionKey(at: date) else {
                throw PGPError.noMatchingKey
            }
            guard seen.insert(key.fingerprint).inserted else { continue }
            packets.append(
                Packet(
                    .publicKeyEncryptedSessionKey,
                    body: try encryptSessionKey(sessionKey, to: key, hidden: hideRecipients)))
        }

        var literal: [UInt8] = [0x62, 0]
        literal.appendU32(UInt32(date.timeIntervalSince1970))
        literal += data
        var content: [Packet] = []
        if let signer, let signing = signer.signingKey {
            var onePass: [UInt8] = [3, 0x00, HashAlgorithm.sha256.rawValue]
            onePass.append(signing.publicKey.algorithm?.rawValue ?? 22)
            onePass += signing.publicKey.keyID
            onePass.append(1)
            content.append(Packet(.onePassSignature, body: onePass))
            content.append(Packet(.literalData, body: literal))
            content.append(
                Packet(.signature, body: try Signature.make(document: data, by: signing, at: date)))
        } else {
            content.append(Packet(.literalData, body: literal))
        }

        let block = SymmetricAlgorithm.blockSize
        var prefix = randomBytes(block)
        prefix += prefix.suffix(2)
        var plain = prefix + Packet.serialize(content) + [0xD3, 0x14]
        plain += HashAlgorithm.sha1.digest(plain)
        let encrypted = try Primitives.cfb(
            plain, key: sessionKey, iv: [UInt8](repeating: 0, count: block), encrypt: true)
        packets.append(Packet(.encryptedProtectedData, body: [1] + encrypted))
        return Armor.encode(Packet.serialize(packets), as: .message)
    }

    /// A detached, armored signature over `data` (RFC 3156), by `signer`
    /// (unlocked).
    public static func sign(
        _ data: [UInt8], by signer: SecretKey, date: Date = .now
    ) throws -> String {
        guard let key = signer.signingKey else { throw PGPError.noMatchingKey }
        let body = try Signature.make(document: data, by: key, at: date)
        return Armor.encode(Packet.serialize([Packet(.signature, body: body)]), as: .signature)
    }

    private static func encryptSessionKey(
        _ sessionKey: [UInt8], to key: PublicKeyPacket, hidden: Bool
    ) throws -> [UInt8] {
        let payload =
            [SymmetricAlgorithm.aes256.rawValue] + sessionKey + Primitives.checksum(sessionKey)
        var body: [UInt8] = [3] + (hidden ? [UInt8](repeating: 0, count: 8) : key.keyID)
        body.append(key.algorithm?.rawValue ?? 0)
        switch key.material {
        case .ecdh(let curve, let oid, let point, let kdfHash, let kdfCipher):
            let (ephemeral, shared) = try ECDH.ephemeral(curve: curve, recipient: point)
            let kek = ECDH.kdf(
                shared, oid: oid, hash: kdfHash, cipher: kdfCipher, fingerprint: key.fingerprint)
            let pad = 8 - payload.count % 8
            let wrapped = try Primitives.wrap(
                payload + [UInt8](repeating: UInt8(pad), count: pad), with: kek)
            body.appendMPI(ephemeral)
            body.append(UInt8(wrapped.count))
            body += wrapped
        case .rsa(let n, let e):
            guard let publicKey = RSAKeys.publicKey(n: n, e: e) else {
                throw PGPError.crypto("RSA key")
            }
            var error: Unmanaged<CFError>?
            guard
                let encrypted = SecKeyCreateEncryptedData(
                    publicKey, .rsaEncryptionPKCS1, Data(payload) as CFData, &error) as Data?
            else { throw PGPError.crypto("RSA encryption") }
            body.appendMPI([UInt8](encrypted))
        default:
            throw PGPError.unsupported("encrypting to this key type")
        }
        return body
    }
}

/// ECDH as RFC 6637 and RFC 9580 define it for OpenPGP.
enum ECDH {
    static func shared(curve: Curve, secret: SecretMaterial, ephemeral: [UInt8]) throws -> [UInt8] {
        switch (curve, secret) {
        case (.curve25519Legacy, .x25519(let scalar)):
            let point = ephemeral.count == 33 ? Array(ephemeral.dropFirst()) : ephemeral
            let privateKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: scalar)
            let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: point)
            return try raw(privateKey.sharedSecretFromKeyAgreement(with: publicKey))
        case (.p256, .nist(_, let scalar)):
            let privateKey = try P256.KeyAgreement.PrivateKey(
                rawRepresentation: scalar.padded(to: 32))
            let publicKey = try P256.KeyAgreement.PublicKey(x963Representation: ephemeral)
            return try raw(privateKey.sharedSecretFromKeyAgreement(with: publicKey))
        case (.p384, .nist(_, let scalar)):
            let privateKey = try P384.KeyAgreement.PrivateKey(
                rawRepresentation: scalar.padded(to: 48))
            let publicKey = try P384.KeyAgreement.PublicKey(x963Representation: ephemeral)
            return try raw(privateKey.sharedSecretFromKeyAgreement(with: publicKey))
        case (.p521, .nist(_, let scalar)):
            let privateKey = try P521.KeyAgreement.PrivateKey(
                rawRepresentation: scalar.padded(to: 66))
            let publicKey = try P521.KeyAgreement.PublicKey(x963Representation: ephemeral)
            return try raw(privateKey.sharedSecretFromKeyAgreement(with: publicKey))
        default:
            throw PGPError.unsupported("ECDH curve")
        }
    }

    /// A fresh ephemeral key against `recipient`: its public point as
    /// OpenPGP writes it, and the shared secret.
    static func ephemeral(curve: Curve, recipient: [UInt8]) throws -> ([UInt8], [UInt8]) {
        switch curve {
        case .curve25519Legacy:
            let point = recipient.count == 33 ? Array(recipient.dropFirst()) : recipient
            let privateKey = Curve25519.KeyAgreement.PrivateKey()
            let shared = try raw(
                privateKey.sharedSecretFromKeyAgreement(
                    with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: point)))
            return ([0x40] + [UInt8](privateKey.publicKey.rawRepresentation), shared)
        case .p256:
            let privateKey = P256.KeyAgreement.PrivateKey()
            let shared = try raw(
                privateKey.sharedSecretFromKeyAgreement(
                    with: P256.KeyAgreement.PublicKey(x963Representation: recipient)))
            return ([UInt8](privateKey.publicKey.x963Representation), shared)
        case .p384:
            let privateKey = P384.KeyAgreement.PrivateKey()
            let shared = try raw(
                privateKey.sharedSecretFromKeyAgreement(
                    with: P384.KeyAgreement.PublicKey(x963Representation: recipient)))
            return ([UInt8](privateKey.publicKey.x963Representation), shared)
        case .p521:
            let privateKey = P521.KeyAgreement.PrivateKey()
            let shared = try raw(
                privateKey.sharedSecretFromKeyAgreement(
                    with: P521.KeyAgreement.PublicKey(x963Representation: recipient)))
            return ([UInt8](privateKey.publicKey.x963Representation), shared)
        default:
            throw PGPError.unsupported("ECDH curve")
        }
    }

    private static func raw(_ secret: SharedSecret) -> [UInt8] {
        secret.withUnsafeBytes { [UInt8]($0) }
    }

    /// The key-encryption key: the hash of the shared secret and the
    /// recipient's parameters (RFC 6637 §7).
    static func kdf(
        _ shared: [UInt8], oid: [UInt8], hash: HashAlgorithm, cipher: SymmetricAlgorithm,
        fingerprint: [UInt8]
    ) -> [UInt8] {
        var parameters: [UInt8] = [UInt8(oid.count)] + oid
        parameters.append(PublicKeyAlgorithm.ecdh.rawValue)
        parameters += [3, 1, hash.rawValue, cipher.rawValue]
        parameters += Array("Anonymous Sender    ".utf8)
        parameters += fingerprint
        return Array(hash.digest([0, 0, 0, 1] + shared + parameters).prefix(cipher.keyLength))
    }
}
